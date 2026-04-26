#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

static int has_arg(int argc, char **argv, const char *needle) {
    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], needle) == 0) {
            return 1;
        }
    }
    return 0;
}

static void list_avds(void) {
    const char *userProfile = getenv("USERPROFILE");
    if (!userProfile) {
        return;
    }

    char pattern[MAX_PATH * 4];
    int written = snprintf(pattern, sizeof(pattern), "%s\\.android\\avd\\*.ini", userProfile);
    if (written < 0 || (size_t)written >= sizeof(pattern)) {
        return;
    }

    WIN32_FIND_DATAA findData;
    HANDLE find = FindFirstFileA(pattern, &findData);
    if (find == INVALID_HANDLE_VALUE) {
        return;
    }

    do {
        if ((findData.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
            char *dot = strrchr(findData.cFileName, '.');
            if (dot) {
                *dot = '\0';
            }
            puts(findData.cFileName);
        }
    } while (FindNextFileA(find, &findData));

    FindClose(find);
}

int main(int argc, char **argv) {
    if (has_arg(argc, argv, "-version") || has_arg(argc, argv, "--version")) {
        puts("Android Emulator Windows ARM64 bootstrap shim 0.1.0");
        puts("This is not a boot-capable emulator runtime.");
        return 0;
    }

    if (has_arg(argc, argv, "-accel-check")) {
        puts("accel:");
        puts("0");
        puts("WHPX bootstrap gate is handled by scripts\\qemu-smoke.ps1.");
        return 0;
    }

    if (has_arg(argc, argv, "-list-avds")) {
        list_avds();
        return 0;
    }

    fprintf(stderr, "Android Emulator Windows ARM64 bootstrap shim only supports -version, -accel-check, and -list-avds.\n");
    fprintf(stderr, "Use scripts\\qemu-smoke.ps1 for WHPX validation. Replace this shim with the real ported emulator before boot tests.\n");
    return 2;
}
