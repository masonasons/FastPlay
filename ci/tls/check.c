/* Do FFmpeg and curl reach an HTTPS address, certificate checked, with the
   libraries ci/tls/build.sh made? Built and run by engine.yml. */
#include <curl/curl.h>
#include <libavformat/avformat.h>
#include <openssl/crypto.h>
#include <stdio.h>

static size_t Drop(char* data, size_t size, size_t count, void* user) {
    (void)data; (void)user;
    return size * count;
}

int main(void) {
    const char* url = "https://github.com/robots.txt";
    printf("%s, %s\n", OpenSSL_version(OPENSSL_VERSION), curl_version());

    curl_global_init(CURL_GLOBAL_DEFAULT);
    CURL* curl = curl_easy_init();
    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, Drop);
    CURLcode code = curl_easy_perform(curl);
    printf("curl: %s\n", curl_easy_strerror(code));
    curl_easy_cleanup(curl);

    AVDictionary* options = NULL;
    av_dict_set(&options, "tls_verify", "1", 0);
    AVIOContext* io = NULL;
    int opened = avio_open2(&io, url, AVIO_FLAG_READ, NULL, &options);
    unsigned char byte;
    int got = opened < 0 ? opened : avio_read(io, &byte, 1);
    printf("FFmpeg: %s\n", got == 1 ? "No error" : av_err2str(got));
    av_dict_free(&options);
    avio_closep(&io);
    return code == CURLE_OK && got == 1 ? 0 : 1;
}
