#pragma once
#ifndef FASTPLAY_PLATFORM_H
#define FASTPLAY_PLATFORM_H

// Operating system specific startup and facts, implemented per platform in src/platform.

#include <string>

// Runs first thing at startup, before any audio library is loaded.
// On Windows: load DLLs from the lib folder beside FastPlay.exe.
void PlatformStartup();

// The system and processor, for the user agent: "Windows 11 10.0.26200; x64",
// "macOS 14.5; arm64".
std::string GetSystemDescription();

#ifdef __APPLE__
class wxFrame;
// Catch the keys typed into a window before macOS dispatches them, so a shortcut
// that is also a menu item's key equivalent does not perform the menu item (which
// VoiceOver would announce). The handler gets the key as MOD_* flags (MOD_CONTROL
// is Command, MOD_ALT is Option, MOD_WIN is Control) and a Windows virtual key
// code, and returns true to swallow it. `holdHandler` sees keys going down (and
// repeating) and coming up, first, for keys that act while held. Menu key
// equivalents are suspended while another window is focused, so dialogs keep
// their typing and editing keys.
void StartShortcutMonitor(wxFrame* frame, bool (*handler)(unsigned modifiers, unsigned vk),
                          bool (*holdHandler)(unsigned modifiers, unsigned vk, bool down, bool repeat));
void StopShortcutMonitor();

class wxWindow;
// Show a view that wxWidgets draws itself (and VoiceOver cannot see) to VoiceOver as
// static text reading `text`. Call again whenever the text changes; the change is
// not announced, it is read when VoiceOver next comes to the view.
void SetAccessibleText(wxWindow* window, const std::wstring& text);

class wxMenu;
// Make `menu` (an empty menu in the menu bar, with wxWidgets' automatic Window menu
// turned off) the Window menu: Minimize, Zoom, `title` with Cmd+0, which calls `show`
// (to bring the main window back after it was closed), Bring All to Front, and the
// windows and commands macOS adds.
void SetUpWindowMenu(wxMenu* menu, const std::wstring& title, void (*show)());
#endif

#endif // FASTPLAY_PLATFORM_H
