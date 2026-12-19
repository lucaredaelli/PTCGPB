/* RegionCapClient.c - Ultra-lightweight shared-memory client for RegionCapDaemon.
   Imports ONLY kernel32.dll (+ CRT) (0 D3D11 / DXGI / WinRT / NVIDIA DLLs). */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#ifndef RC_STOP_EVENT
#define RC_STOP_EVENT     "Local\\PTCGPB_RegionCap_Stop_v1"
#endif

static const char* rc_get_pipe_name(void) {
#ifdef RC_PIPE_NAME
    return RC_PIPE_NAME;
#else
    static char buf[96] = {0};
    if (!buf[0]) {
        DWORD sid = 0;
        ProcessIdToSessionId(GetCurrentProcessId(), &sid);
        snprintf(buf, sizeof(buf), "\\\\.\\pipe\\PTCGPB_RegionCap_v1_s%lu", (unsigned long)sid);
    }
    return buf;
#endif
}
#define RC_MAX_SLOTS      32
#define RC_SLOT_HDR_BYTES 64
#define RC_FLAG_FORCE_COPY 1u
#define RC_FLAG_MODE_WGC   2u
#define RC_FLAG_MODE_DWM   4u
#define RC_FLAG_MODE_MASK  (RC_FLAG_MODE_WGC | RC_FLAG_MODE_DWM)
#define RCC_EXPORT __declspec(dllexport)

typedef struct {
    uint64_t hwnd;
    uint32_t flags;
    uint32_t reserved;
} RC_Request;

typedef struct {
    int32_t ok;
    int32_t slotIdx;
    int32_t w;
    int32_t h;
    int32_t stride;
    uint32_t shmEpoch;
    uint32_t lastErr;
    uint32_t wasSkipped;
    uint64_t seq;
    uint64_t skipHits;
    uint64_t gpuCopies;
} RC_Response;

typedef struct {
    int valid;
    HWND hwnd;
    int32_t slotIdx;
    uint32_t shmEpoch;
    HANDLE hMap;
    uint8_t* view;
    int32_t w;
    int32_t h;
    int32_t stride;
    uint64_t seq;
    uint64_t lastGrabMs;
    uint32_t lastModeFlags;
} ClientSlotMap;

static HANDLE g_pipe = INVALID_HANDLE_VALUE;
static ClientSlotMap g_maps[RC_MAX_SLOTS];
static uint32_t g_lastErr = 0;
static uint32_t g_lastWasSkipped = 0;
static uint64_t g_lastSkipHits = 0;
static uint64_t g_lastGpuCopies = 0;
static uint64_t g_baseSkipHits = 0;
static uint64_t g_baseGpuCopies = 0;

static void unmap_all(void) {
    for (int i = 0; i < RC_MAX_SLOTS; i++) {
        if (g_maps[i].view) UnmapViewOfFile(g_maps[i].view);
        if (g_maps[i].hMap) CloseHandle(g_maps[i].hMap);
        memset(&g_maps[i], 0, sizeof(g_maps[i]));
    }
}

RCC_EXPORT void RCC_Disconnect(void) {
    if (g_pipe != INVALID_HANDLE_VALUE) {
        CloseHandle(g_pipe);
        g_pipe = INVALID_HANDLE_VALUE;
    }
    unmap_all();
}

RCC_EXPORT int RCC_Connect(void) {
    if (g_pipe != INVALID_HANDLE_VALUE)
        return 1;
    const char* pipeName = rc_get_pipe_name();
    for (int attempt = 0; attempt < 20; attempt++) {
        HANDLE h = CreateFileA(pipeName, GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
        if (h != INVALID_HANDLE_VALUE) {
            DWORD mode = PIPE_READMODE_MESSAGE;
            SetNamedPipeHandleState(h, &mode, NULL, NULL);
            g_pipe = h;
            return 1;
        }
        DWORD err = GetLastError();
        if (err == ERROR_FILE_NOT_FOUND)
            break;
        if (err == ERROR_PIPE_BUSY)
            WaitNamedPipeA(pipeName, 200);
        else
            Sleep(50);
    }
    return 0;
}

static ClientSlotMap* ensure_mapped(int32_t slotIdx, uint32_t shmEpoch, HWND hwnd) {
    if (slotIdx < 0 || slotIdx >= RC_MAX_SLOTS)
        return NULL;
    ClientSlotMap* m = &g_maps[slotIdx];
    if (m->valid && m->shmEpoch == shmEpoch && m->view) {
        m->hwnd = hwnd;
        return m;
    }
    if (m->view) { UnmapViewOfFile(m->view); m->view = NULL; }
    if (m->hMap) { CloseHandle(m->hMap); m->hMap = NULL; }
    m->valid = 0;

    char name[128];
    snprintf(name, sizeof(name), "Local\\PTCGPB_CapSlot_%d_%u", slotIdx, shmEpoch);
    HANDLE hMap = OpenFileMappingA(FILE_MAP_READ, FALSE, name);
    if (!hMap)
        return NULL;
    uint8_t* view = (uint8_t*)MapViewOfFile(hMap, FILE_MAP_READ, 0, 0, 0);
    if (!view) {
        CloseHandle(hMap);
        return NULL;
    }
    m->valid = 1;
    m->hwnd = hwnd;
    m->slotIdx = slotIdx;
    m->shmEpoch = shmEpoch;
    m->hMap = hMap;
    m->view = view;
    return m;
}

RCC_EXPORT const uint8_t* RCC_GrabFrameEx(
    HWND hwnd, uint32_t maxAgeMs, uint32_t flags,
    int* outW, int* outH, int* outStride, uint64_t* outSeq)
{
    if (!hwnd) return NULL;

    uint64_t now = GetTickCount64();
    uint32_t modeFlags = flags & RC_FLAG_MODE_MASK;
    if (maxAgeMs > 0 && !(flags & RC_FLAG_FORCE_COPY)) {
        for (int i = 0; i < RC_MAX_SLOTS; i++) {
            if (g_maps[i].valid && g_maps[i].hwnd == hwnd && g_maps[i].view &&
                g_maps[i].lastModeFlags == modeFlags &&
                (now - g_maps[i].lastGrabMs) < maxAgeMs) {
                g_lastWasSkipped = 0;
                if (outW) *outW = g_maps[i].w;
                if (outH) *outH = g_maps[i].h;
                if (outStride) *outStride = g_maps[i].stride;
                if (outSeq) *outSeq = g_maps[i].seq;
                return g_maps[i].view + RC_SLOT_HDR_BYTES;
            }
        }
    }

    if (g_pipe == INVALID_HANDLE_VALUE && !RCC_Connect())
        return NULL;

    RC_Request req;
    req.hwnd = (uint64_t)(uintptr_t)hwnd;
    req.flags = flags;
    req.reserved = 0;

    RC_Response resp = {0};
    DWORD cbRead = 0;
    BOOL ok = TransactNamedPipe(g_pipe, &req, sizeof(req), &resp, sizeof(resp), &cbRead, NULL);
    if (!ok) {
        RCC_Disconnect();
        if (!RCC_Connect()) {
            g_lastErr = 100;
            return NULL;
        }
        memset(&resp, 0, sizeof(resp));
        cbRead = 0;
        ok = TransactNamedPipe(g_pipe, &req, sizeof(req), &resp, sizeof(resp), &cbRead, NULL);
        if (!ok) {
            g_lastErr = GetLastError();
            RCC_Disconnect();
            return NULL;
        }
    }

    if (cbRead < sizeof(RC_Response) || !resp.ok) {
        g_lastErr = (cbRead < sizeof(RC_Response)) ? 101u : resp.lastErr;
        g_lastWasSkipped = 0;
        return NULL;
    }

    if (resp.w <= 0 || resp.h <= 0 || resp.stride < resp.w * 4) {
        g_lastErr = 102u;
        g_lastWasSkipped = 0;
        return NULL;
    }

    ClientSlotMap* m = ensure_mapped(resp.slotIdx, resp.shmEpoch, hwnd);
    if (!m) {
        g_lastErr = 103u;
        g_lastWasSkipped = 0;
        return NULL;
    }

    m->w = resp.w;
    m->h = resp.h;
    m->stride = resp.stride;
    m->seq = resp.seq;
    m->lastGrabMs = GetTickCount64();
    m->lastModeFlags = modeFlags;

    g_lastErr = 0;
    g_lastWasSkipped = resp.wasSkipped;
    g_lastSkipHits = resp.skipHits;
    g_lastGpuCopies = resp.gpuCopies;

    if (outW) *outW = resp.w;
    if (outH) *outH = resp.h;
    if (outStride) *outStride = resp.stride;
    if (outSeq) *outSeq = resp.seq;
    return m->view + RC_SLOT_HDR_BYTES;
}

RCC_EXPORT const uint8_t* RCC_GrabFrame(
    HWND hwnd, uint32_t maxAgeMs,
    int* outW, int* outH, int* outStride, uint64_t* outSeq)
{
    return RCC_GrabFrameEx(hwnd, maxAgeMs, 0, outW, outH, outStride, outSeq);
}

RCC_EXPORT uint32_t RCC_WasLastSkipped(void) {
    return g_lastWasSkipped;
}

RCC_EXPORT void RCC_ResetStats(HWND hwnd) {
    (void)hwnd;
    g_baseSkipHits = g_lastSkipHits;
    g_baseGpuCopies = g_lastGpuCopies;
}

RCC_EXPORT uint64_t RCC_GetLastSkipHits(void) {
    return (g_lastSkipHits >= g_baseSkipHits) ? (g_lastSkipHits - g_baseSkipHits) : g_lastSkipHits;
}

RCC_EXPORT uint64_t RCC_GetLastGpuCopies(void) {
    return (g_lastGpuCopies >= g_baseGpuCopies) ? (g_lastGpuCopies - g_baseGpuCopies) : g_lastGpuCopies;
}

RCC_EXPORT uint32_t RCC_LastErr(void) {
    return g_lastErr;
}

RCC_EXPORT int RCC_SignalStop(void) {
    HANDLE h = OpenEventA(EVENT_MODIFY_STATE, FALSE, RC_STOP_EVENT);
    if (!h) return 0;
    SetEvent(h);
    CloseHandle(h);
    return 1;
}
