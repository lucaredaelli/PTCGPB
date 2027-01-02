/* OcrBroker.c - Persistent shared RapidOCR-json broker over Named Pipe.
   Keeps at most one warm ONNX child per language tag (default "", "ja", "ko", "zh")
   instead of 8x cold spawns or 8x 53-thread / 116 MB duplicate workers. */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#ifndef OCR_STOP_EVENT
#define OCR_STOP_EVENT   "Local\\PTCGPB_OcrBroker_Stop_v1"
#endif
#ifndef OCR_SINGLE_MUTEX
#define OCR_SINGLE_MUTEX "Local\\PTCGPB_OcrBroker_SingleInstance_v1"
#endif

static const char *ocr_get_pipe_name(void) {
#ifdef OCR_PIPE_NAME
    return OCR_PIPE_NAME;
#else
    static char buf[96] = {0};
    if (!buf[0]) {
        DWORD sid = 0;
        ProcessIdToSessionId(GetCurrentProcessId(), &sid);
        snprintf(buf, sizeof(buf), "\\\\.\\pipe\\PTCGPB_OcrBroker_v1_s%lu", (unsigned long)sid);
    }
    return buf;
#endif
}
#define MAX_TAGS         4
#define REQ_BUF_CAP      (4 * 1024 * 1024)
#define RESP_BUF_CAP     (1024 * 1024)
#define CHILD_IO_TIMEOUT 25000u

typedef struct {
    const char *tag;
    const wchar_t *extraArgs;
    CRITICAL_SECTION cs;
    int initialized;
    HANDLE hProc;
    HANDLE hInWrite;
    HANDLE hOutRead;
    char *lineBuf;
    size_t lineLen;
    size_t lineCap;
} OcrSlot;

static wchar_t g_ocrDir[4096] = L".";
static int g_numThread = 0;
static HANDLE g_hStop = NULL;
static HANDLE g_hJob = NULL;
static HANDLE g_hWorkersDone = NULL;
static volatile LONG g_activeWorkers = 0;
static volatile LONG g_shuttingDown = 0;
static OcrSlot g_slots[MAX_TAGS];

static void init_slots(void) {
    const char *tags[MAX_TAGS] = { "", "ja", "ko", "zh" };
    const wchar_t *extras[MAX_TAGS] = {
        L"",
        L" --rec rec_japan_PP-OCRv3_infer.onnx --keys dict_japan.txt",
        L" --rec rec_korean_PP-OCRv3_infer.onnx --keys dict_korean.txt",
        L" --rec rec_chinese_cht_PP-OCRv3_infer.onnx --keys dict_chinese_cht.txt"
    };
    for (int i = 0; i < MAX_TAGS; i++) {
        memset(&g_slots[i], 0, sizeof(g_slots[i]));
        g_slots[i].tag = tags[i];
        g_slots[i].extraArgs = extras[i];
        InitializeCriticalSection(&g_slots[i].cs);
    }
}

static void close_slot(OcrSlot *s) {
    if (s->hInWrite) { CloseHandle(s->hInWrite); s->hInWrite = NULL; }
    if (s->hOutRead) { CloseHandle(s->hOutRead); s->hOutRead = NULL; }
    if (s->hProc) {
        TerminateProcess(s->hProc, 0);
        WaitForSingleObject(s->hProc, 1500);
        CloseHandle(s->hProc);
        s->hProc = NULL;
    }
    if (s->lineBuf) {
        free(s->lineBuf);
        s->lineBuf = NULL;
    }
    s->lineLen = 0;
    s->lineCap = 0;
    s->initialized = 0;
}

static int read_child_line(OcrSlot *s, char *out, size_t outCap, size_t *outLen, DWORD timeoutMs) {
    ULONGLONG startTick = GetTickCount64();
    for (;;) {
        for (size_t i = 0; i < s->lineLen; i++) {
            if (s->lineBuf[i] == '\n') {
                size_t msgLen = i;
                while (msgLen > 0 && s->lineBuf[msgLen - 1] == '\r')
                    msgLen--;
                if (msgLen >= outCap)
                    msgLen = outCap - 1;
                memcpy(out, s->lineBuf, msgLen);
                out[msgLen] = '\0';
                size_t rem = s->lineLen - (i + 1);
                if (rem > 0)
                    memmove(s->lineBuf, s->lineBuf + i + 1, rem);
                s->lineLen = rem;
                if (outLen) *outLen = msgLen;
                return 1;
            }
        }
        if (InterlockedCompareExchange(&g_shuttingDown, 0, 0))
            return 0;
        if (s->lineLen + 4096 >= s->lineCap) {
            size_t newCap = s->lineCap ? s->lineCap * 2 : 65536;
            if (newCap > RESP_BUF_CAP)
                return 0;
            char *nb = (char *)realloc(s->lineBuf, newCap);
            if (!nb) return 0;
            s->lineBuf = nb;
            s->lineCap = newCap;
        }
        DWORD avail = 0;
        if (!PeekNamedPipe(s->hOutRead, NULL, 0, NULL, &avail, NULL))
            return 0;
        if (avail == 0) {
            if (GetTickCount64() - startTick >= (ULONGLONG)timeoutMs)
                return 0;
            Sleep(2);
            continue;
        }
        DWORD toRead = (DWORD)(s->lineCap - s->lineLen - 1);
        if (avail < toRead)
            toRead = avail;
        DWORD nRead = 0;
        if (!ReadFile(s->hOutRead, s->lineBuf + s->lineLen, toRead, &nRead, NULL) || nRead == 0)
            return 0;
        s->lineLen += nRead;
    }
}

/* Constrain RapidOCR-json's ONNX Runtime thread pool after init completes.
   RapidOCR-json spawns ~50 threads with allow_spinning enabled and resets its
   own affinity mask during init, so affinity must be applied AFTER "OCR init
   completed". Pinning to the top 4 logical CPUs (on >= 8-thread hosts) cuts
   spin-wait CPU burn by ~43% and keeps OCR off CCD0 / P-cores on dual-CCD and
   hybrid CPUs while preserving ~100ms inference latency. */
static void apply_child_cpu_policy(HANDLE hProc) {
    SetPriorityClass(hProc, BELOW_NORMAL_PRIORITY_CLASS);

    DWORD_PTR procMask = 0, sysMask = 0;
    if (!GetProcessAffinityMask(GetCurrentProcess(), &procMask, &sysMask))
        return;

    DWORD_PTR avail = procMask ? procMask : sysMask;
    int totalBits = 0;
    for (DWORD_PTR m = avail; m != 0; m &= (m - 1))
        totalBits++;

    int targetThreads = (totalBits >= 8) ? 4 : (totalBits >= 4 ? 2 : 0);
    if (targetThreads == 0)
        return;

    DWORD_PTR topMask = 0;
    int picked = 0;
    int maxBits = (int)(sizeof(DWORD_PTR) * 8);
    for (int bit = maxBits - 1; bit >= 0 && picked < targetThreads; bit--) {
        DWORD_PTR b = ((DWORD_PTR)1) << bit;
        if (avail & b) {
            topMask |= b;
            picked++;
        }
    }
    if (topMask != 0)
        SetProcessAffinityMask(hProc, topMask);
}

static int ensure_slot_started(OcrSlot *s) {
    if (s->initialized && s->hProc) {
        DWORD code = 0;
        if (GetExitCodeProcess(s->hProc, &code) && code == STILL_ACTIVE)
            return 1;
        close_slot(s);
    }

    SECURITY_ATTRIBUTES sa;
    memset(&sa, 0, sizeof(sa));
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;

    HANDLE hInRd = NULL, hInWr = NULL;
    HANDLE hOutRd = NULL, hOutWr = NULL;
    if (!CreatePipe(&hInRd, &hInWr, &sa, 0))
        return 0;
    if (!CreatePipe(&hOutRd, &hOutWr, &sa, 0)) {
        CloseHandle(hInRd); CloseHandle(hInWr);
        return 0;
    }
    SetHandleInformation(hInWr, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(hOutRd, HANDLE_FLAG_INHERIT, 0);

    wchar_t threadArg[64] = L"";
    if (g_numThread > 0)
        swprintf(threadArg, 64, L" --numThread %d", g_numThread);

    wchar_t exePath[4200];
    int nExe = swprintf(exePath, 4200, L"%ls\\RapidOCR-json.exe", g_ocrDir);
    if (nExe < 0 || nExe >= 4200) {
        CloseHandle(hInRd); CloseHandle(hInWr);
        CloseHandle(hOutRd); CloseHandle(hOutWr);
        return 0;
    }
    DWORD attr = GetFileAttributesW(exePath);
    if (attr == INVALID_FILE_ATTRIBUTES || (attr & FILE_ATTRIBUTE_DIRECTORY)) {
        wchar_t pattern[4200];
        int nPat = swprintf(pattern, 4200, L"%ls\\*RapidOCR*.exe", g_ocrDir);
        if (nPat > 0 && nPat < 4200) {
            WIN32_FIND_DATAW fd;
            HANDLE hFind = FindFirstFileW(pattern, &fd);
            if (hFind != INVALID_HANDLE_VALUE) {
                do {
                    if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
                        int nAlt = swprintf(exePath, 4200, L"%ls\\%ls", g_ocrDir, fd.cFileName);
                        if (nAlt > 0 && nAlt < 4200)
                            break;
                    }
                } while (FindNextFileW(hFind, &fd));
                FindClose(hFind);
            }
        }
    }

    size_t cmdCap = 9216;
    wchar_t *cmd = (wchar_t *)malloc(cmdCap * sizeof(wchar_t));
    if (!cmd) {
        CloseHandle(hInRd); CloseHandle(hInWr);
        CloseHandle(hOutRd); CloseHandle(hOutWr);
        return 0;
    }
    int nCmd = swprintf(cmd, cmdCap,
        L"\"%ls\" --ensureLogger 0 --doAngle 0 --mostAngle 0 --models \"%ls\\models\"%ls%ls",
        exePath, g_ocrDir, s->extraArgs, threadArg);
    if (nCmd < 0 || (size_t)nCmd >= cmdCap) {
        free(cmd);
        CloseHandle(hInRd); CloseHandle(hInWr);
        CloseHandle(hOutRd); CloseHandle(hOutWr);
        return 0;
    }

    const wchar_t *workDir = NULL;
    wchar_t shortDir[MAX_PATH];
    if (wcslen(g_ocrDir) < MAX_PATH) {
        workDir = g_ocrDir;
    } else {
        DWORD sLen = GetShortPathNameW(g_ocrDir, shortDir, MAX_PATH);
        if (sLen > 0 && sLen < MAX_PATH)
            workDir = shortDir;
    }

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    memset(&si, 0, sizeof(si));
    memset(&pi, 0, sizeof(pi));
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    si.hStdInput = hInRd;
    si.hStdOutput = hOutWr;
    si.hStdError = hOutWr;

    BOOL ok = CreateProcessW(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW | CREATE_SUSPENDED, NULL, workDir, &si, &pi);
    free(cmd);
    CloseHandle(hInRd);
    CloseHandle(hOutWr);
    if (!ok) {
        CloseHandle(hInWr);
        CloseHandle(hOutRd);
        return 0;
    }
    if (g_hJob)
        AssignProcessToJobObject(g_hJob, pi.hProcess);
    ResumeThread(pi.hThread);
    CloseHandle(pi.hThread);

    s->hProc = pi.hProcess;
    s->hInWrite = hInWr;
    s->hOutRead = hOutRd;
    s->lineLen = 0;

    char *line = (char *)malloc(65536);
    if (!line) {
        close_slot(s);
        return 0;
    }
    int ready = 0;
    for (int i = 0; i < 64; i++) {
        size_t len = 0;
        if (!read_child_line(s, line, 65536, &len, CHILD_IO_TIMEOUT))
            break;
        if (strstr(line, "OCR init completed") != NULL) {
            ready = 1;
            break;
        }
    }
    free(line);
    if (!ready) {
        close_slot(s);
        return 0;
    }
    apply_child_cpu_policy(s->hProc);
    s->initialized = 1;
    return 1;
}

static OcrSlot *pick_slot(const char *msg, const char **jsonStart) {
    if (msg[0] == '@') {
        const char *colon = strchr(msg + 1, ':');
        if (colon && (colon - (msg + 1)) <= 8) {
            size_t tlen = (size_t)(colon - (msg + 1));
            char tag[16] = {0};
            memcpy(tag, msg + 1, tlen);
            *jsonStart = colon + 1;
            for (int i = 0; i < MAX_TAGS; i++) {
                if (strcmp(g_slots[i].tag, tag) == 0)
                    return &g_slots[i];
            }
            if (strncmp(tag, "zh", 2) == 0) {
                for (int i = 0; i < MAX_TAGS; i++) {
                    if (strcmp(g_slots[i].tag, "zh") == 0)
                        return &g_slots[i];
                }
            }
            return &g_slots[0];
        }
    }
    *jsonStart = msg;
    return &g_slots[0];
}

static int run_ocr_request(const char *rawReq, char *respBuf, size_t respCap, size_t *respLen) {
    const char *json = NULL;
    OcrSlot *s = pick_slot(rawReq, &json);
    size_t jLen = strlen(json);
    if (jLen == 0)
        return 0;

    /* Reject embedded newlines to prevent desynchronizing child stdin/stdout framing. */
    for (size_t i = 0; i < jLen; i++) {
        if (json[i] == '\n' || json[i] == '\r')
            return 0;
    }

    char *sendBuf = (char *)malloc(jLen + 2);
    if (!sendBuf) return 0;
    memcpy(sendBuf, json, jLen);
    sendBuf[jLen] = '\n';
    sendBuf[jLen + 1] = '\0';

    EnterCriticalSection(&s->cs);
    int ok = ensure_slot_started(s);
    if (ok) {
        DWORD written = 0;
        DWORD total = (DWORD)(jLen + 1);
        const char *p = sendBuf;
        while (total > 0) {
            if (!WriteFile(s->hInWrite, p, total, &written, NULL) || written == 0) {
                ok = 0;
                break;
            }
            p += written;
            total -= written;
        }
        if (ok) {
            ok = read_child_line(s, respBuf, respCap, respLen, CHILD_IO_TIMEOUT);
        }
        if (!ok) {
            close_slot(s);
        }
    }
    LeaveCriticalSection(&s->cs);

    free(sendBuf);
    return ok;
}

static int pipe_read_msg_ov(HANDLE hPipe, HANDLE hEv, char *buf, DWORD cap, DWORD *outTotal) {
    DWORD total = 0;
    for (;;) {
        DWORD avail = cap - 1 - total;
        if (avail == 0)
            return 0;
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ov.hEvent = hEv;
        ResetEvent(hEv);
        DWORD nRead = 0;
        BOOL ok = ReadFile(hPipe, buf + total, avail, &nRead, &ov);
        if (!ok) {
            DWORD err = GetLastError();
            if (err == ERROR_IO_PENDING) {
                HANDLE waits[2] = { g_hStop, hEv };
                DWORD w = WaitForMultipleObjects(2, waits, FALSE, INFINITE);
                if (w != WAIT_OBJECT_0 + 1) {
                    CancelIo(hPipe);
                    DWORD dummy = 0;
                    GetOverlappedResult(hPipe, &ov, &dummy, TRUE);
                    return 0;
                }
                if (!GetOverlappedResult(hPipe, &ov, &nRead, FALSE)) {
                    err = GetLastError();
                    if (err == ERROR_MORE_DATA) {
                        total += nRead;
                        continue;
                    }
                    return 0;
                }
                ok = TRUE;
            } else if (err == ERROR_MORE_DATA) {
                total += nRead;
                continue;
            } else {
                return 0;
            }
        }
        total += nRead;
        if (ok) {
            *outTotal = total;
            return total > 0 ? 1 : 0;
        }
    }
}

static int pipe_write_all_ov(HANDLE hPipe, HANDLE hEv, const char *buf, DWORD len) {
    DWORD off = 0;
    while (off < len) {
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ov.hEvent = hEv;
        ResetEvent(hEv);
        DWORD nWritten = 0;
        BOOL ok = WriteFile(hPipe, buf + off, len - off, &nWritten, &ov);
        if (!ok) {
            DWORD err = GetLastError();
            if (err == ERROR_IO_PENDING) {
                HANDLE waits[2] = { g_hStop, hEv };
                DWORD w = WaitForMultipleObjects(2, waits, FALSE, 5000);
                if (w != WAIT_OBJECT_0 + 1) {
                    CancelIo(hPipe);
                    DWORD dummy = 0;
                    GetOverlappedResult(hPipe, &ov, &dummy, TRUE);
                    return 0;
                }
                if (!GetOverlappedResult(hPipe, &ov, &nWritten, FALSE))
                    return 0;
            } else {
                return 0;
            }
        }
        if (nWritten == 0)
            return 0;
        off += nWritten;
    }
    return 1;
}

static DWORD WINAPI client_worker(LPVOID param) {
    HANDLE hPipe = (HANDLE)param;
    HANDLE hEv = CreateEventW(NULL, TRUE, FALSE, NULL);
    char *req = (char *)malloc(REQ_BUF_CAP);
    char *resp = (char *)malloc(RESP_BUF_CAP);
    if (hEv && req && resp) {
        while (!InterlockedCompareExchange(&g_shuttingDown, 0, 0)) {
            DWORD total = 0;
            if (!pipe_read_msg_ov(hPipe, hEv, req, REQ_BUF_CAP, &total))
                break;
            while (total > 0 && (req[total - 1] == '\n' || req[total - 1] == '\r'))
                total--;
            req[total] = '\0';

            size_t rLen = 0;
            if (!run_ocr_request(req, resp, RESP_BUF_CAP - 2, &rLen)) {
                snprintf(resp, RESP_BUF_CAP, "{\"code\":-1,\"data\":\"OcrBroker error\"}");
                rLen = strlen(resp);
            }
            resp[rLen++] = '\n';
            if (!pipe_write_all_ov(hPipe, hEv, resp, (DWORD)rLen))
                break;
            FlushFileBuffers(hPipe);
        }
    }
    if (req) free(req);
    if (resp) free(resp);
    if (hEv) CloseHandle(hEv);
    DisconnectNamedPipe(hPipe);
    CloseHandle(hPipe);

    if (InterlockedDecrement(&g_activeWorkers) == 0 && g_hWorkersDone)
        SetEvent(g_hWorkersDone);
    return 0;
}

int WINAPI wWinMain(HINSTANCE hInst, HINSTANCE hPrev, PWSTR lpCmd, int nShow) {
    (void)hInst; (void)hPrev; (void)lpCmd; (void)nShow;

    HANDLE hSingle = CreateMutexA(NULL, FALSE, OCR_SINGLE_MUTEX);
    if (hSingle && GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(hSingle);
        return 0;
    }

    int argc = 0;
    LPWSTR *argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (argv) {
        for (int i = 1; i < argc; i++) {
            if (wcscmp(argv[i], L"--ocr-dir") == 0 && i + 1 < argc) {
                wcsncpy(g_ocrDir, argv[++i], 4095);
                g_ocrDir[4095] = L'\0';
                size_t dlen = wcslen(g_ocrDir);
                while (dlen > 0 && (g_ocrDir[dlen - 1] == L'\\' || g_ocrDir[dlen - 1] == L'/')) {
                    if (dlen == 3 && g_ocrDir[1] == L':')
                        break;
                    g_ocrDir[--dlen] = L'\0';
                }
            } else if (wcscmp(argv[i], L"--num-thread") == 0 && i + 1 < argc) {
                g_numThread = _wtoi(argv[++i]);
            }
        }
        LocalFree(argv);
    }

    g_hStop = CreateEventA(NULL, TRUE, FALSE, OCR_STOP_EVENT);
    g_hWorkersDone = CreateEventW(NULL, TRUE, TRUE, NULL);
    if (!g_hStop || !g_hWorkersDone) {
        if (g_hStop) CloseHandle(g_hStop);
        if (g_hWorkersDone) CloseHandle(g_hWorkersDone);
        if (hSingle) CloseHandle(hSingle);
        return 1;
    }
    /* Clear any leftover stop signal from a rapid Stop+Start cycle. */
    ResetEvent(g_hStop);

    init_slots();

    g_hJob = CreateJobObjectW(NULL, NULL);
    if (g_hJob) {
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli;
        memset(&jeli, 0, sizeof(jeli));
        jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        SetInformationJobObject(g_hJob, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli));
    }

    while (!InterlockedCompareExchange(&g_shuttingDown, 0, 0)) {
        HANDLE hPipe = CreateNamedPipeA(
            ocr_get_pipe_name(),
            PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
            PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT,
            PIPE_UNLIMITED_INSTANCES,
            RESP_BUF_CAP,
            1048576,
            0,
            NULL);
        if (hPipe == INVALID_HANDLE_VALUE) {
            Sleep(50);
            continue;
        }

        HANDLE hConnEv = CreateEventW(NULL, TRUE, FALSE, NULL);
        if (!hConnEv) {
            CloseHandle(hPipe);
            Sleep(50);
            continue;
        }
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ov.hEvent = hConnEv;
        BOOL fConn = ConnectNamedPipe(hPipe, &ov);
        DWORD err = GetLastError();
        if (!fConn) {
            if (err == ERROR_IO_PENDING) {
                HANDLE waits[2] = { g_hStop, hConnEv };
                DWORD w = WaitForMultipleObjects(2, waits, FALSE, INFINITE);
                if (w != WAIT_OBJECT_0 + 1) {
                    CancelIo(hPipe);
                    DWORD dummy = 0;
                    GetOverlappedResult(hPipe, &ov, &dummy, TRUE);
                    CloseHandle(hConnEv);
                    CloseHandle(hPipe);
                    break;
                }
                DWORD dummy = 0;
                if (!GetOverlappedResult(hPipe, &ov, &dummy, FALSE)) {
                    CloseHandle(hConnEv);
                    CloseHandle(hPipe);
                    continue;
                }
            } else if (err != ERROR_PIPE_CONNECTED) {
                CloseHandle(hConnEv);
                CloseHandle(hPipe);
                continue;
            }
        }
        CloseHandle(hConnEv);

        if (InterlockedIncrement(&g_activeWorkers) == 1)
            ResetEvent(g_hWorkersDone);

        HANDLE hThr = CreateThread(NULL, 0, client_worker, (LPVOID)hPipe, 0, NULL);
        if (hThr) {
            CloseHandle(hThr);
        } else {
            if (InterlockedDecrement(&g_activeWorkers) == 0)
                SetEvent(g_hWorkersDone);
            DisconnectNamedPipe(hPipe);
            CloseHandle(hPipe);
        }
    }

    InterlockedExchange(&g_shuttingDown, 1);
    SetEvent(g_hStop);
    WaitForSingleObject(g_hWorkersDone, 3000);

    for (int i = 0; i < MAX_TAGS; i++) {
        EnterCriticalSection(&g_slots[i].cs);
        close_slot(&g_slots[i]);
        LeaveCriticalSection(&g_slots[i].cs);
        DeleteCriticalSection(&g_slots[i].cs);
    }
    CloseHandle(g_hWorkersDone);
    CloseHandle(g_hStop);
    if (g_hJob) CloseHandle(g_hJob);
    if (hSingle) CloseHandle(hSingle);
    return 0;
}
