// Installing an update on Linux. The download is a .tar.gz holding the FastPlay
// executable, which is all FastPlay is. It is unpacked beside the running one and
// checked, and then takes its place in one step: Linux lets a running program's file
// be replaced, so there is never a moment without a working FastPlay. FastPlay then
// quits, and a shell waiting for that starts the new one.

#include "updater.h"
#include "updater_internal.h"
#include "app_ui.h"
#include "paths.h"
#include "subprocess.h"
#include "utils.h"

#include <climits>
#include <cstdlib>
#include <filesystem>
#include <spawn.h>
#include <sstream>
#include <string>
#include <unistd.h>

extern char** environ;

namespace fs = std::filesystem;

namespace {

const wchar_t* const kReleasesHint = L" Download the new version from the FastPlay releases page.";

void Fail(const std::wstring& message) {
    ShowMessage(message, L"Update Error", MessageIcon::Error);
}

// The file FastPlay is running from, with links followed, whatever it is called.
std::string RunningExecutable() {
    char buf[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf));
    if (n <= 0 || n == static_cast<ssize_t>(sizeof(buf))) return "";
    std::string path(buf, static_cast<size_t>(n));
    // How Linux names it when the file has been replaced since FastPlay started
    const std::string deleted = " (deleted)";
    if (path.size() > deleted.size() && path.compare(path.size() - deleted.size(), deleted.size(), deleted) == 0) {
        path.resize(path.size() - deleted.size());
    }
    return path;
}

// The libraries (or versions of them) a program needs and this system does not have,
// one to a line; empty when it can start, or when there is no ldd to ask.
std::string MissingLibraries(const std::string& program) {
    std::string output, errors, missing;
    int exitCode = -1;
    // (in English, whatever the user's language, to find "not found" in it)
    if (!RunProcessCapture(L"env", {L"LC_ALL=C", L"ldd", Utf8ToWide(program)}, output, &errors, &exitCode)) return "";
    std::istringstream lines(output + "\n" + errors);
    for (std::string line; std::getline(lines, line);) {
        if (line.find("not found") == std::string::npos) continue;
        line.erase(0, line.find_first_not_of(" \t"));
        missing += "\n" + line;
    }
    return missing;
}

// Start a program once this process has ended.
bool StartAfterExit(std::string program) {
    std::string shell = "/bin/sh", flag = "-c", name = "sh", pid = std::to_string(getpid());
    std::string script = "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec \"$2\"";
    char* argv[] = {shell.data(), flag.data(), script.data(), name.data(), pid.data(), program.data(), nullptr};

    // In a session of its own, so it outlives FastPlay, and without FastPlay's open
    // files: the new FastPlay could not listen where the old one's socket still was.
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclosefrom_np(&actions, STDERR_FILENO + 1);
    pid_t child = 0;
    int err = posix_spawn(&child, shell.c_str(), &actions, &attr, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    return err == 0;
}

}  // namespace

// In the user's own folder, not /tmp, where other users could put a file first.
std::wstring UpdateZipPath() {
    return GetDataDirectory() + L"FastPlay-update.tar.gz";
}

std::wstring UpdateInstallerPath() {
    return GetDataDirectory() + L"FastPlay-update.bin";  // there is no Linux installer; never downloaded
}

void ApplyUpdate() {
    std::string archive = WideToUtf8(UpdateZipPath());
    std::error_code ec;
    if (!fs::is_regular_file(archive, ec)) {
        Fail(L"Update file not found. The download may have failed.");
        return;
    }

    std::string executable = RunningExecutable();
    if (executable.empty()) {
        fs::remove(archive, ec);
        Fail(std::wstring(L"FastPlay could not find its own file to replace it.") + kReleasesHint);
        return;
    }
    // Beside the executable, so that moving it into place is a single step
    std::string folder = fs::path(executable).parent_path().string();
    std::string staging = (fs::path(folder) / ".FastPlay-update-XXXXXX").string();
    if (!mkdtemp(staging.data())) {
        fs::remove(archive, ec);
        Fail(Utf8ToWide("FastPlay cannot replace itself in " + folder + " (no permission, or the disk is full). "
                        "If it was installed as a package, update it with your package manager.") + kReleasesHint);
        return;
    }

    std::string output;
    int exitCode = -1;
    RunProcessCapture(L"tar", {L"-xzf", Utf8ToWide(archive), L"--no-same-owner", L"-C", Utf8ToWide(staging), L"FastPlay"},
                      output, nullptr, &exitCode);
    fs::remove(archive, ec);
    std::string updated = staging + "/FastPlay";
    if (exitCode != 0 || !fs::is_regular_file(fs::symlink_status(updated, ec)) || access(updated.c_str(), X_OK) != 0) {
        fs::remove_all(staging, ec);
        Fail(L"The downloaded update could not be unpacked.");
        return;
    }

    std::string missing = MissingLibraries(updated);
    if (!missing.empty()) {
        fs::remove_all(staging, ec);
        Fail(Utf8ToWide("The new version was not installed, because it cannot run on this system. It needs:" + missing));
        return;
    }

    fs::rename(updated, executable, ec);
    std::error_code ignored;
    fs::remove_all(staging, ignored);
    if (ec) {
        Fail(Utf8ToWide("FastPlay could not replace " + executable + ": " + ec.message() + "."));
        return;
    }

    if (!StartAfterExit(executable)) {
        ShowMessage(L"The update is installed. Restart FastPlay to use it.", L"Update", MessageIcon::Info);
        return;
    }
    CloseMainWindow();
}
