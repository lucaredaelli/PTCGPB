#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>

#define NB_EXPORT __declspec(dllexport)

typedef int (*fn_nemu_connect)(const wchar_t* path, int index);
typedef void (*fn_nemu_disconnect)(int handle);
typedef int (*fn_nemu_get_display_id)(int handle, const char* pkg, int app_idx);
typedef int (*fn_nemu_capture_display)(int handle, int display_id, int buffer_size, int* width, int* height, void* pixels);
typedef int (*fn_nemu_input_text)(int handle, int buf_size, const char* buf);
typedef int (*fn_nemu_input_event_touch_down)(int handle, int display_id, int x, int y);
typedef int (*fn_nemu_input_event_touch_up)(int handle, int display_id);
typedef int (*fn_nemu_input_event_key_down)(int handle, int display_id, int key_code);
typedef int (*fn_nemu_input_event_key_up)(int handle, int display_id, int key_code);

static HMODULE g_ipcMod = NULL;
static fn_nemu_connect g_connect = NULL;
static fn_nemu_disconnect g_disconnect = NULL;
static fn_nemu_get_display_id g_getDisplayId = NULL;
static fn_nemu_capture_display g_captureDisplay = NULL;
static fn_nemu_input_text g_inputText = NULL;
static fn_nemu_input_event_touch_down g_touchDown = NULL;
static fn_nemu_input_event_touch_up g_touchUp = NULL;
static fn_nemu_input_event_key_down g_keyDown = NULL;
static fn_nemu_input_event_key_up g_keyUp = NULL;

static void* nb_alloc(size_t sz) {
    return HeapAlloc(GetProcessHeap(), 0, sz ? sz : 1);
}

static void* nb_realloc(void* p, size_t sz) {
    if (!p) return nb_alloc(sz);
    return HeapReAlloc(GetProcessHeap(), 0, p, sz ? sz : 1);
}

static void nb_free(void* p) {
    if (p) HeapFree(GetProcessHeap(), 0, p);
}

static void nb_zero(void* dst, size_t n) {
    uint8_t* d = (uint8_t*)dst;
    for (size_t i = 0; i < n; i++) d[i] = 0;
}

static void nb_copy(void* dst, const void* src, size_t n) {
    uint8_t* d = (uint8_t*)dst;
    const uint8_t* s = (const uint8_t*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
}

static int nb_memeq(const void* a, const void* b, size_t n) {
    const uint8_t* pa = (const uint8_t*)a;
    const uint8_t* pb = (const uint8_t*)b;
    for (size_t i = 0; i < n; i++) {
        if (pa[i] != pb[i]) return 0;
    }
    return 1;
}

static size_t nb_strlen(const char* s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

static size_t nb_wcslen(const wchar_t* s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

static void* nb_proc(HMODULE mod, const char* name) {
    return (void*)GetProcAddress(mod, name);
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) {
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(hinst);
    }
    return TRUE;
}

NB_EXPORT int NI_LoadDll(const wchar_t* dllPath) {
    if (!dllPath || !dllPath[0]) return -1;
    if (g_ipcMod) return 1;

    HMODULE mod = LoadLibraryW(dllPath);
    if (!mod) return -2;

    g_connect = (fn_nemu_connect)nb_proc(mod, "nemu_connect");
    g_disconnect = (fn_nemu_disconnect)nb_proc(mod, "nemu_disconnect");
    g_getDisplayId = (fn_nemu_get_display_id)nb_proc(mod, "nemu_get_display_id");
    g_captureDisplay = (fn_nemu_capture_display)nb_proc(mod, "nemu_capture_display");
    g_inputText = (fn_nemu_input_text)nb_proc(mod, "nemu_input_text");
    g_touchDown = (fn_nemu_input_event_touch_down)nb_proc(mod, "nemu_input_event_touch_down");
    g_touchUp = (fn_nemu_input_event_touch_up)nb_proc(mod, "nemu_input_event_touch_up");
    g_keyDown = (fn_nemu_input_event_key_down)nb_proc(mod, "nemu_input_event_key_down");
    g_keyUp = (fn_nemu_input_event_key_up)nb_proc(mod, "nemu_input_event_key_up");

    if (!g_connect || !g_disconnect || !g_getDisplayId || !g_captureDisplay ||
        !g_inputText || !g_touchDown || !g_touchUp || !g_keyDown || !g_keyUp) {
        FreeLibrary(mod);
        g_connect = NULL;
        g_disconnect = NULL;
        g_getDisplayId = NULL;
        g_captureDisplay = NULL;
        g_inputText = NULL;
        g_touchDown = NULL;
        g_touchUp = NULL;
        g_keyDown = NULL;
        g_keyUp = NULL;
        return -3;
    }

    g_ipcMod = mod;
    return 0;
}

NB_EXPORT int NI_Connect(const wchar_t* mumuPath, int vmIndex) {
    if (!g_connect || !mumuPath) return -1;
    return g_connect(mumuPath, vmIndex);
}

NB_EXPORT void NI_Disconnect(int handle) {
    if (g_disconnect && handle > 0) {
        g_disconnect(handle);
    }
}

NB_EXPORT int NI_GetDisplayId(int handle, const char* pkg, int appIdx) {
    if (!g_getDisplayId || handle <= 0 || !pkg) return -1;
    return g_getDisplayId(handle, pkg, appIdx);
}

NB_EXPORT int NI_ProbeDisplaySize(int handle, int displayId, int* outW, int* outH) {
    if (!g_captureDisplay || handle <= 0 || !outW || !outH) return -1;
    int w = 0, h = 0;
    int rc = g_captureDisplay(handle, displayId, 0, &w, &h, NULL);
    *outW = w;
    *outH = h;
    return rc;
}

NB_EXPORT int NI_Tap(int handle, int displayId, int x, int y, int holdMs) {
    if (!g_touchDown || !g_touchUp || handle <= 0) return -1;
    int rc = g_touchDown(handle, displayId, x, y);
    if (rc != 0) return rc;
    if (holdMs > 0) Sleep((DWORD)holdMs);
    return g_touchUp(handle, displayId);
}

NB_EXPORT int NI_Swipe(int handle, int displayId, int x1, int y1, int x2, int y2, int durMs) {
    if (!g_touchDown || !g_touchUp || handle <= 0) return -1;
    if (durMs < 1) durMs = 1;

    ULONGLONG startMs = GetTickCount64();
    int lastX = x1;
    int lastY = y1;
    int rc = g_touchDown(handle, displayId, x1, y1);
    if (rc != 0) return rc;

    for (;;) {
        ULONGLONG elapsed = GetTickCount64() - startMs;
        if (elapsed >= (ULONGLONG)durMs) break;

        ULONGLONG rem = (ULONGLONG)durMs - elapsed;
        Sleep((DWORD)(rem < 10 ? rem : 10));

        elapsed = GetTickCount64() - startMs;
        if (elapsed >= (ULONGLONG)durMs) break;

        int cx = x1 + (int)(((int64_t)(x2 - x1) * (int64_t)elapsed) / (int64_t)durMs);
        int cy = y1 + (int)(((int64_t)(y2 - y1) * (int64_t)elapsed) / (int64_t)durMs);
        if (cx != lastX || cy != lastY) {
            rc = g_touchDown(handle, displayId, cx, cy);
            if (rc != 0) {
                g_touchUp(handle, displayId);
                return rc;
            }
            lastX = cx;
            lastY = cy;
        }
    }

    if (lastX != x2 || lastY != y2) {
        rc = g_touchDown(handle, displayId, x2, y2);
        if (rc != 0) {
            g_touchUp(handle, displayId);
            return rc;
        }
    }
    return g_touchUp(handle, displayId);
}

NB_EXPORT int NI_Text(int handle, const char* utf8Text) {
    if (!g_inputText || handle <= 0 || !utf8Text) return -1;
    int len = (int)nb_strlen(utf8Text);
    return g_inputText(handle, len, utf8Text);
}

NB_EXPORT int NI_Key(int handle, int displayId, int keyCode, int holdMs) {
    if (!g_keyDown || !g_keyUp || handle <= 0) return -1;
    int rc = g_keyDown(handle, displayId, keyCode);
    if (rc != 0) return rc;
    if (holdMs > 0) Sleep((DWORD)holdMs);
    return g_keyUp(handle, displayId, keyCode);
}

/* ---------------- Zero-CRT PNG Capture (NI_CapturePng) ---------------- */

static void nb_be32(uint8_t* p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xFFu);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static uint32_t g_crcTable[256];
static LONG g_crcInit = 0;

static void nb_crc32_init(void) {
    if (InterlockedCompareExchange(&g_crcInit, 1, 0) == 0) {
        for (uint32_t n = 0; n < 256u; n++) {
            uint32_t c = n;
            for (int k = 0; k < 8; k++) {
                if (c & 1u)
                    c = 0xEDB88320u ^ (c >> 1);
                else
                    c >>= 1;
            }
            g_crcTable[n] = c;
        }
        InterlockedExchange(&g_crcInit, 2);
    } else {
        while (InterlockedCompareExchange(&g_crcInit, 2, 2) != 2) {
            Sleep(0);
        }
    }
}

static uint32_t nb_crc32_calc(uint32_t crc, const uint8_t* data, size_t len) {
    uint32_t c = ~crc;
    for (size_t i = 0; i < len; i++) {
        c = g_crcTable[(c ^ data[i]) & 0xFFu] ^ (c >> 8);
    }
    return ~c;
}

static uint32_t nb_adler32(const uint8_t* data, size_t len) {
    const uint32_t MOD_ADLER = 65521u;
    uint32_t s1 = 1u;
    uint32_t s2 = 0u;
    size_t i = 0;
    while (i < len) {
        size_t chunk = len - i;
        if (chunk > 5552u) chunk = 5552u;
        for (size_t j = 0; j < chunk; j++) {
            s1 += data[i + j];
            s2 += s1;
        }
        s1 %= MOD_ADLER;
        s2 %= MOD_ADLER;
        i += chunk;
    }
    return (s2 << 16) | s1;
}

static size_t nb_write_png_chunk(uint8_t* dst, const char type[4], const uint8_t* data, uint32_t len) {
    nb_be32(dst, len);
    dst[4] = (uint8_t)type[0];
    dst[5] = (uint8_t)type[1];
    dst[6] = (uint8_t)type[2];
    dst[7] = (uint8_t)type[3];
    if (len > 0 && data) {
        nb_copy(dst + 8, data, len);
    }
    uint32_t crc = nb_crc32_calc(0u, dst + 4, (size_t)len + 4u);
    nb_be32(dst + 8 + len, crc);
    return 12u + (size_t)len;
}

NB_EXPORT int NI_CapturePng(int handle, int displayId, const wchar_t* outPath) {
    if (!g_captureDisplay || handle <= 0 || !outPath || !outPath[0]) return -1;

    int w = 0, h = 0;
    if (g_captureDisplay(handle, displayId, 0, &w, &h, NULL) != 0 ||
        w <= 0 || h <= 0 || w > 4096 || h > 4096) {
        return -2;
    }

    size_t rgbaSize = (size_t)w * (size_t)h * 4u;
    uint8_t* rgbaBuf = (uint8_t*)nb_alloc(rgbaSize);
    if (!rgbaBuf) return -4;

    int w2 = w, h2 = h;
    int rc = g_captureDisplay(handle, displayId, (int)rgbaSize, &w2, &h2, rgbaBuf);
    if (rc != 0 || w2 != w || h2 != h) {
        nb_free(rgbaBuf);
        return -3;
    }

    size_t rowBytes = 1u + (size_t)w * 3u;
    size_t rawLen = (size_t)h * rowBytes;
    uint8_t* rawBuf = (uint8_t*)nb_alloc(rawLen);
    if (!rawBuf) {
        nb_free(rgbaBuf);
        return -4;
    }

    /* MuMu nemu_capture_display returns bottom-up RGBA; encode as top-down 24-bit RGB. */
    for (int y = 0; y < h; y++) {
        uint8_t* dstRow = rawBuf + (size_t)y * rowBytes;
        const uint8_t* srcRow = rgbaBuf + (size_t)(h - 1 - y) * (size_t)w * 4u;
        dstRow[0] = 0u;
        for (int x = 0; x < w; x++) {
            size_t di = 1u + (size_t)x * 3u;
            size_t si = (size_t)x * 4u;
            dstRow[di + 0] = srcRow[si + 0];
            dstRow[di + 1] = srcRow[si + 1];
            dstRow[di + 2] = srcRow[si + 2];
        }
    }
    nb_free(rgbaBuf);

    uint32_t adler = nb_adler32(rawBuf, rawLen);
    size_t numBlocks = (rawLen + 65534u) / 65535u;
    if (numBlocks == 0u) numBlocks = 1u;
    size_t zlibLen = 2u + rawLen + numBlocks * 5u + 4u;
    uint8_t* zlibBuf = (uint8_t*)nb_alloc(zlibLen);
    if (!zlibBuf) {
        nb_free(rawBuf);
        return -4;
    }

    size_t zpos = 0;
    zlibBuf[zpos++] = 0x78u;
    zlibBuf[zpos++] = 0x01u;
    size_t srcOff = 0;
    for (size_t b = 0; b < numBlocks; b++) {
        size_t rem = rawLen - srcOff;
        uint32_t blen = (rem > 65535u) ? 65535u : (uint32_t)rem;
        uint32_t bnlen = (~blen) & 0xFFFFu;
        int isLast = (b + 1u == numBlocks);
        zlibBuf[zpos++] = isLast ? 0x01u : 0x00u;
        zlibBuf[zpos++] = (uint8_t)(blen & 0xFFu);
        zlibBuf[zpos++] = (uint8_t)((blen >> 8) & 0xFFu);
        zlibBuf[zpos++] = (uint8_t)(bnlen & 0xFFu);
        zlibBuf[zpos++] = (uint8_t)((bnlen >> 8) & 0xFFu);
        if (blen > 0u) {
            nb_copy(zlibBuf + zpos, rawBuf + srcOff, blen);
            zpos += blen;
            srcOff += blen;
        }
    }
    nb_free(rawBuf);
    nb_be32(zlibBuf + zpos, adler);
    zpos += 4u;

    size_t pngSize = 8u + 25u + 12u + zpos + 12u;
    uint8_t* pngBuf = (uint8_t*)nb_alloc(pngSize);
    if (!pngBuf) {
        nb_free(zlibBuf);
        return -4;
    }

    nb_crc32_init();

    static const uint8_t pngSig[8] = { 0x89u, 0x50u, 0x4Eu, 0x47u, 0x0Du, 0x0Au, 0x1Au, 0x0Au };
    size_t ppos = 0;
    nb_copy(pngBuf + ppos, pngSig, 8u);
    ppos += 8u;

    uint8_t ihdr[13];
    nb_be32(ihdr + 0, (uint32_t)w);
    nb_be32(ihdr + 4, (uint32_t)h);
    ihdr[8] = 8u;  /* bit depth */
    ihdr[9] = 2u;  /* color type: RGB */
    ihdr[10] = 0u; /* compression */
    ihdr[11] = 0u; /* filter */
    ihdr[12] = 0u; /* interlace */
    ppos += nb_write_png_chunk(pngBuf + ppos, "IHDR", ihdr, 13u);
    ppos += nb_write_png_chunk(pngBuf + ppos, "IDAT", zlibBuf, (uint32_t)zpos);
    nb_free(zlibBuf);
    ppos += nb_write_png_chunk(pngBuf + ppos, "IEND", NULL, 0u);

    HANDLE hf = CreateFileW(outPath, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (hf == INVALID_HANDLE_VALUE) {
        nb_free(pngBuf);
        return -5;
    }

    int writeOk = 1;
    size_t writtenTotal = 0;
    while (writtenTotal < ppos) {
        DWORD toWrite = (DWORD)((ppos - writtenTotal > 0x1000000u) ? 0x1000000u : (ppos - writtenTotal));
        DWORD written = 0;
        if (!WriteFile(hf, pngBuf + writtenTotal, toWrite, &written, NULL) || written == 0) {
            writeOk = 0;
            break;
        }
        writtenTotal += written;
    }
    CloseHandle(hf);
    nb_free(pngBuf);

    if (!writeOk) {
        DeleteFileW(outPath);
        return -5;
    }
    return 0;
}

/* ---------------- Zero-conhost Pipe Shell (PS_*) ---------------- */

#define MAX_PS_SLOTS 64

typedef struct {
    int inUse;
    HANDLE hProcess;
    HANDLE hJob;
    HANDLE hStdinWrite;
    HANDLE hStdoutRead;
    uint32_t pid;
    char* rxBuf;
    size_t rxLen;
    size_t rxCap;
    size_t rxLineStart;
} PsSlot;

static PsSlot g_psSlots[MAX_PS_SLOTS];
static CRITICAL_SECTION g_psLock;
static LONG g_psLockInit = 0;

static void EnsurePsLock(void) {
    if (InterlockedCompareExchange(&g_psLockInit, 1, 0) == 0) {
        InitializeCriticalSection(&g_psLock);
        nb_zero(g_psSlots, sizeof(g_psSlots));
        InterlockedExchange(&g_psLockInit, 2);
    } else {
        while (InterlockedCompareExchange(&g_psLockInit, 2, 2) != 2) {
            Sleep(0);
        }
    }
}

static PsSlot* GetSlot(int slot) {
    if (slot < 0 || slot >= MAX_PS_SLOTS) return NULL;
    if (!g_psSlots[slot].inUse) return NULL;
    return &g_psSlots[slot];
}

NB_EXPORT int PS_Start(const wchar_t* cmdLine) {
    if (!cmdLine || !cmdLine[0]) return -1;
    EnsurePsLock();

    size_t cmdLen = nb_wcslen(cmdLine);
    wchar_t* mutCmd = (wchar_t*)nb_alloc((cmdLen + 1) * sizeof(wchar_t));
    if (!mutCmd) return -2;
    nb_copy(mutCmd, cmdLine, (cmdLen + 1) * sizeof(wchar_t));

    SECURITY_ATTRIBUTES sa;
    sa.nLength = sizeof(sa);
    sa.lpSecurityDescriptor = NULL;
    sa.bInheritHandle = TRUE;

    HANDLE hStdinRead = NULL, hStdinWrite = NULL;
    HANDLE hStdoutRead = NULL, hStdoutWrite = NULL;
    HANDLE hJob = NULL;

    if (!CreatePipe(&hStdinRead, &hStdinWrite, &sa, 0) ||
        !CreatePipe(&hStdoutRead, &hStdoutWrite, &sa, 65536)) {
        if (hStdinRead) CloseHandle(hStdinRead);
        if (hStdinWrite) CloseHandle(hStdinWrite);
        if (hStdoutRead) CloseHandle(hStdoutRead);
        if (hStdoutWrite) CloseHandle(hStdoutWrite);
        nb_free(mutCmd);
        return -3;
    }

    SetHandleInformation(hStdinWrite, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(hStdoutRead, HANDLE_FLAG_INHERIT, 0);

    hJob = CreateJobObjectW(NULL, NULL);
    if (hJob) {
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli;
        nb_zero(&jeli, sizeof(jeli));
        jeli.BasicLimitInformation.LimitFlags =
            JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK;
        SetInformationJobObject(hJob, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli));
    }

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    nb_zero(&si, sizeof(si));
    nb_zero(&pi, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    si.hStdInput = hStdinRead;
    si.hStdOutput = hStdoutWrite;
    si.hStdError = hStdoutWrite;

    BOOL ok = CreateProcessW(
        NULL,
        mutCmd,
        NULL,
        NULL,
        TRUE,
        CREATE_NO_WINDOW | CREATE_SUSPENDED,
        NULL,
        NULL,
        &si,
        &pi
    );

    nb_free(mutCmd);
    CloseHandle(hStdinRead);
    CloseHandle(hStdoutWrite);

    if (!ok) {
        CloseHandle(hStdinWrite);
        CloseHandle(hStdoutRead);
        if (hJob) CloseHandle(hJob);
        return -4;
    }

    size_t initCap = 8192;
    char* rxBuf = (char*)nb_alloc(initCap);
    if (!rxBuf) {
        TerminateProcess(pi.hProcess, 1);
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
        CloseHandle(hStdinWrite);
        CloseHandle(hStdoutRead);
        if (hJob) CloseHandle(hJob);
        return -2;
    }

    if (hJob && !AssignProcessToJobObject(hJob, pi.hProcess)) {
        CloseHandle(hJob);
        hJob = NULL;
    }

    EnterCriticalSection(&g_psLock);
    int slotIdx = -1;
    for (int i = 0; i < MAX_PS_SLOTS; i++) {
        if (!g_psSlots[i].inUse) {
            g_psSlots[i].inUse = 1;
            g_psSlots[i].hProcess = pi.hProcess;
            g_psSlots[i].hJob = hJob;
            g_psSlots[i].hStdinWrite = hStdinWrite;
            g_psSlots[i].hStdoutRead = hStdoutRead;
            g_psSlots[i].pid = (uint32_t)pi.dwProcessId;
            g_psSlots[i].rxBuf = rxBuf;
            g_psSlots[i].rxLen = 0;
            g_psSlots[i].rxCap = initCap;
            g_psSlots[i].rxLineStart = 0;
            slotIdx = i;
            break;
        }
    }
    LeaveCriticalSection(&g_psLock);

    if (slotIdx < 0) {
        nb_free(rxBuf);
        TerminateProcess(pi.hProcess, 1);
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
        CloseHandle(hStdinWrite);
        CloseHandle(hStdoutRead);
        if (hJob) CloseHandle(hJob);
        return -5;
    }

    ResumeThread(pi.hThread);
    CloseHandle(pi.hThread);
    return slotIdx;
}

NB_EXPORT int PS_IsAlive(int slot) {
    EnsurePsLock();
    EnterCriticalSection(&g_psLock);
    PsSlot* s = GetSlot(slot);
    HANDLE hProc = s ? s->hProcess : NULL;
    LeaveCriticalSection(&g_psLock);
    if (!hProc) return 0;

    DWORD exitCode = 0;
    if (!GetExitCodeProcess(hProc, &exitCode)) return 0;
    return (exitCode == STILL_ACTIVE) ? 1 : 0;
}

NB_EXPORT uint32_t PS_GetPid(int slot) {
    EnsurePsLock();
    EnterCriticalSection(&g_psLock);
    PsSlot* s = GetSlot(slot);
    uint32_t pid = s ? s->pid : 0;
    LeaveCriticalSection(&g_psLock);
    return pid;
}

NB_EXPORT void PS_ClearRx(int slot) {
    EnsurePsLock();
    EnterCriticalSection(&g_psLock);
    PsSlot* s = GetSlot(slot);
    if (s) {
        s->rxLen = 0;
        s->rxLineStart = 0;
    }
    LeaveCriticalSection(&g_psLock);
}

NB_EXPORT int PS_WriteLine(int slot, const char* utf8Line) {
    EnsurePsLock();
    EnterCriticalSection(&g_psLock);
    PsSlot* s = GetSlot(slot);
    HANDLE hIn = s ? s->hStdinWrite : NULL;
    LeaveCriticalSection(&g_psLock);
    if (!hIn || !utf8Line) return -1;

    size_t len = nb_strlen(utf8Line);
    char* buf = (char*)nb_alloc(len + 2);
    if (!buf) return -2;
    if (len > 0) nb_copy(buf, utf8Line, len);
    buf[len] = '\n';

    DWORD total = (DWORD)(len + 1);
    DWORD writtenTotal = 0;
    while (writtenTotal < total) {
        DWORD w = 0;
        if (!WriteFile(hIn, buf + writtenTotal, total - writtenTotal, &w, NULL) || w == 0) {
            nb_free(buf);
            return -3;
        }
        writtenTotal += w;
    }
    nb_free(buf);
    return (int)writtenTotal;
}

static int LineEndsWith(const char* lineStart, size_t lineLen, const char* marker, size_t markerLen, size_t* outPrefixLen) {
    while (lineLen > 0 && lineStart[lineLen - 1] == '\r') {
        lineLen--;
    }
    if (lineLen < markerLen) return 0;
    if (!nb_memeq(lineStart + (lineLen - markerLen), marker, markerLen)) return 0;
    if (outPrefixLen) *outPrefixLen = lineLen - markerLen;
    return 1;
}

NB_EXPORT int PS_ReadUntilMarker(int slot, const char* marker, uint32_t timeoutMs, char* outBuf, int outCap) {
    EnsurePsLock();
    EnterCriticalSection(&g_psLock);
    PsSlot* s = GetSlot(slot);
    if (!s || !s->hStdoutRead) {
        LeaveCriticalSection(&g_psLock);
        return -1;
    }
    HANDLE hOut = s->hStdoutRead;
    char* acc = s->rxBuf;
    size_t len = s->rxLen;
    size_t cap = s->rxCap;
    size_t lineStart = s->rxLineStart;
    s->rxBuf = NULL;
    s->rxLen = 0;
    s->rxCap = 0;
    s->rxLineStart = 0;
    LeaveCriticalSection(&g_psLock);

    if (!acc) return -1;
    if (outBuf && outCap > 0) outBuf[0] = '\0';

    size_t markerLen = (marker && marker[0]) ? nb_strlen(marker) : 0;
    ULONGLONG startTick = GetTickCount64();
    int found = 0;
    int eof = 0;
    size_t outLen = 0;
    size_t consumeEnd = 0;
    int errCode = 0;

    /* First scan any previously buffered lines preserved across slice timeouts or pipelined reads */
    if (markerLen > 0 && lineStart < len) {
        for (size_t i = lineStart; i < len; i++) {
            if (acc[i] == '\n') {
                size_t prefixLen = 0;
                if (LineEndsWith(acc + lineStart, i - lineStart, marker, markerLen, &prefixLen)) {
                    found = 1;
                    consumeEnd = i + 1;
                    outLen = lineStart + prefixLen;
                    if (prefixLen == 0) {
                        if (outLen > 0 && acc[outLen - 1] == '\n') outLen--;
                        if (outLen > 0 && acc[outLen - 1] == '\r') outLen--;
                    }
                    break;
                }
                lineStart = i + 1;
            }
        }
    }

    if (!found) {
        for (;;) {
            DWORD avail = 0;
            if (!PeekNamedPipe(hOut, NULL, 0, NULL, &avail, NULL)) {
                DWORD err = GetLastError();
                if (err == ERROR_BROKEN_PIPE) {
                    eof = 1;
                    break;
                }
                errCode = -3;
                break;
            }

            if (avail > 0) {
                const size_t MAX_PS_ACC = 64u * 1024u * 1024u;
                if (len + avail + 1 > MAX_PS_ACC) {
                    errCode = -2;
                    break;
                }
                if (len + avail + 1 > cap) {
                    size_t newCap = cap ? cap * 2 : 8192;
                    while (newCap < len + avail + 1) newCap *= 2;
                    if (newCap > MAX_PS_ACC) newCap = MAX_PS_ACC;
                    char* tmp = (char*)nb_realloc(acc, newCap);
                    if (!tmp) {
                        errCode = -2;
                        break;
                    }
                    acc = tmp;
                    cap = newCap;
                }
                DWORD bytesRead = 0;
                if (!ReadFile(hOut, acc + len, avail, &bytesRead, NULL)) {
                    DWORD err = GetLastError();
                    if (err == ERROR_BROKEN_PIPE) {
                        eof = 1;
                        break;
                    }
                    errCode = -3;
                    break;
                }
                if (bytesRead == 0) {
                    eof = 1;
                    break;
                }
                size_t prevLen = len;
                len += bytesRead;

                if (markerLen > 0) {
                    for (size_t i = prevLen; i < len; i++) {
                        if (acc[i] == '\n') {
                            size_t prefixLen = 0;
                            if (LineEndsWith(acc + lineStart, i - lineStart, marker, markerLen, &prefixLen)) {
                                found = 1;
                                consumeEnd = i + 1;
                                outLen = lineStart + prefixLen;
                                if (prefixLen == 0) {
                                    if (outLen > 0 && acc[outLen - 1] == '\n') outLen--;
                                    if (outLen > 0 && acc[outLen - 1] == '\r') outLen--;
                                }
                                break;
                            }
                            lineStart = i + 1;
                        }
                    }
                    if (found) break;
                }
                continue;
            }

            if (GetTickCount64() - startTick >= (ULONGLONG)timeoutMs) {
                errCode = -4;
                break;
            }
            Sleep(1);
        }
    }

    if (!found && errCode == 0 && eof && markerLen > 0 && lineStart < len) {
        size_t prefixLen = 0;
        if (LineEndsWith(acc + lineStart, len - lineStart, marker, markerLen, &prefixLen)) {
            found = 1;
            consumeEnd = len;
            outLen = lineStart + prefixLen;
            if (prefixLen == 0) {
                if (outLen > 0 && acc[outLen - 1] == '\n') outLen--;
                if (outLen > 0 && acc[outLen - 1] == '\r') outLen--;
            }
        }
    }

    if (!found && errCode == 0 && markerLen == 0 && eof) {
        found = 1;
        consumeEnd = len;
        outLen = len;
    }

    int copyLen = 0;
    if (found) {
        if (outBuf && outCap > 0) {
            copyLen = (outLen < (size_t)(outCap - 1)) ? (int)outLen : (outCap - 1);
            if (copyLen > 0) nb_copy(outBuf, acc, (size_t)copyLen);
            outBuf[copyLen] = '\0';
        } else {
            copyLen = (int)outLen;
        }
        size_t rem = (consumeEnd <= len) ? (len - consumeEnd) : 0;
        if (rem > 0) nb_copy(acc, acc + consumeEnd, rem);
        len = rem;
        lineStart = 0;
    } else if (errCode == 0) {
        /* EOF without finding marker */
        len = 0;
        lineStart = 0;
        errCode = -5;
    }

    EnterCriticalSection(&g_psLock);
    PsSlot* sAfter = GetSlot(slot);
    if (sAfter && sAfter->rxBuf == NULL) {
        sAfter->rxBuf = acc;
        sAfter->rxLen = len;
        sAfter->rxCap = cap;
        sAfter->rxLineStart = lineStart;
        acc = NULL;
    }
    LeaveCriticalSection(&g_psLock);

    if (acc) nb_free(acc);
    return found ? copyLen : errCode;
}

NB_EXPORT void PS_Close(int slot) {
    EnsurePsLock();
    HANDLE hProc = NULL, hJob = NULL, hIn = NULL, hOut = NULL;
    char* rxBuf = NULL;

    EnterCriticalSection(&g_psLock);
    PsSlot* s = GetSlot(slot);
    if (s) {
        hProc = s->hProcess;
        hJob = s->hJob;
        hIn = s->hStdinWrite;
        hOut = s->hStdoutRead;
        rxBuf = s->rxBuf;
        nb_zero(s, sizeof(*s));
    }
    LeaveCriticalSection(&g_psLock);

    if (rxBuf) nb_free(rxBuf);
    if (hIn) CloseHandle(hIn);
    if (hOut) CloseHandle(hOut);
    if (hJob) {
        TerminateJobObject(hJob, 0);
        CloseHandle(hJob);
        if (hProc && WaitForSingleObject(hProc, 100) != WAIT_OBJECT_0) {
            TerminateProcess(hProc, 0);
        }
    } else if (hProc) {
        TerminateProcess(hProc, 0);
    }
    if (hProc) {
        WaitForSingleObject(hProc, 50);
        CloseHandle(hProc);
    }
}

NB_EXPORT int PS_RunOnce(const wchar_t* cmdLine, uint32_t timeoutMs, char* outBuf, int outCap) {
    int slot = PS_Start(cmdLine);
    if (slot < 0) return slot;

    EnsurePsLock();
    EnterCriticalSection(&g_psLock);
    if (g_psSlots[slot].inUse && g_psSlots[slot].hStdinWrite) {
        CloseHandle(g_psSlots[slot].hStdinWrite);
        g_psSlots[slot].hStdinWrite = NULL;
    }
    LeaveCriticalSection(&g_psLock);

    int rc = PS_ReadUntilMarker(slot, NULL, timeoutMs, outBuf, outCap);
    PS_Close(slot);
    return rc;
}
