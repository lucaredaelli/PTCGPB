/* RegionCapDaemon.cpp - Single-device shared D3D11 DWM & WGC capture daemon.
   Eliminates duplicate per-worker ID3D11Device + NVIDIA driver allocations
   and copies frames directly into per-HWND named shared memory slots. */

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>

#ifndef RC_STOP_EVENT
#define RC_STOP_EVENT      "Local\\PTCGPB_RegionCap_Stop_v1"
#endif
#ifndef RC_SINGLE_MUTEX
#define RC_SINGLE_MUTEX    "Local\\PTCGPB_RegionCap_SingleInstance_v1"
#endif

static const char *rc_get_pipe_name() {
#ifdef RC_PIPE_NAME
    return RC_PIPE_NAME;
#else
    static char buf[96] = {};
    if (!buf[0]) {
        DWORD sid = 0;
        ProcessIdToSessionId(GetCurrentProcessId(), &sid);
        snprintf(buf, sizeof(buf), "\\\\.\\pipe\\PTCGPB_RegionCap_v1_s%lu", (unsigned long)sid);
    }
    return buf;
#endif
}

static void enable_dpi_awareness() {
    HMODULE hUser32 = GetModuleHandleA("user32.dll");
    if (!hUser32) return;
    typedef BOOL(WINAPI *PFN_SetProcessDpiAwarenessContext)(HANDLE);
    typedef BOOL(WINAPI *PFN_SetProcessDPIAware)(void);
    PFN_SetProcessDpiAwarenessContext pSetCtx =
        (PFN_SetProcessDpiAwarenessContext)(void *)GetProcAddress(hUser32, "SetProcessDpiAwarenessContext");
    if (pSetCtx && pSetCtx((HANDLE)(intptr_t)-4 /* DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 */))
        return;
    PFN_SetProcessDPIAware pSetAware =
        (PFN_SetProcessDPIAware)(void *)GetProcAddress(hUser32, "SetProcessDPIAware");
    if (pSetAware)
        pSetAware();
}
#define RC_MAX_PIPES       16
#define RC_MAX_SLOTS       32
#define RC_SLOT_HDR_BYTES  64
#define RC_FLAG_FORCE_COPY 1u
#define RC_FLAG_MODE_WGC   2u
#define RC_FLAG_MODE_DWM   4u

typedef BOOL(WINAPI *PFN_DwmGetDxSharedSurface)(
    HWND hwnd, HANDLE *phSurface, LUID *pAdapterLuid,
    ULONG *pFmtWindow, ULONG *pPresentFlags, ULONGLONG *pUpdateId);

typedef HRESULT(WINAPI *PFN_DwmGetWindowAttribute)(
    HWND hwnd, DWORD dwAttribute, PVOID pvAttribute, DWORD cbAttribute);

static const DWORD RC_DWMWA_EXTENDED_FRAME_BOUNDS = 9;
static const int WGC_BUFFERS = 3;
static const int32_t WGC_PIXEL_FMT_BGRA8 = 87;

/* ---------------- Minimal dynamic WinRT COM ABI (no windowsapp.lib) ---------------- */

struct WgcHStringHeader {
    union {
        void *Reserved1;
        char Reserved2[24];
    } Reserved;
};

typedef void *WgcHString;
typedef HRESULT(WINAPI *PFN_RoInitialize)(int initType);
typedef HRESULT(WINAPI *PFN_RoGetActivationFactory)(WgcHString activatableClassId, REFIID iid, void **factory);
typedef HRESULT(WINAPI *PFN_WindowsCreateStringReference)(
    PCWSTR sourceString, UINT32 length, WgcHStringHeader *hstringHeader, WgcHString *string);
typedef HRESULT(WINAPI *PFN_CreateDirect3D11DeviceFromDXGIDevice)(
    IDXGIDevice *dxgiDevice, IUnknown **graphicsDevice);

struct WgcSizeInt32 {
    int32_t Width;
    int32_t Height;
};

struct WgcEventToken {
    int64_t value;
};

struct WgcIInspectable : public IUnknown {
    virtual HRESULT STDMETHODCALLTYPE GetIids(ULONG *iidCount, IID **iids) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetRuntimeClassName(WgcHString *className) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetTrustLevel(int32_t *trustLevel) = 0;
};

struct WgcIClosable : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE Close(void) = 0;
};

struct WgcITypedEventHandler : public IUnknown {
    virtual HRESULT STDMETHODCALLTYPE Invoke(void *sender, void *args) = 0;
};

struct WgcID3D11Multithread : public IUnknown {
    virtual void STDMETHODCALLTYPE Enter(void) = 0;
    virtual void STDMETHODCALLTYPE Leave(void) = 0;
    virtual BOOL STDMETHODCALLTYPE SetMultithreadProtected(BOOL bMTProtect) = 0;
    virtual BOOL STDMETHODCALLTYPE GetMultithreadProtected(void) = 0;
};

struct WgcIDirect3DDxgiInterfaceAccess : public IUnknown {
    virtual HRESULT STDMETHODCALLTYPE GetInterface(REFIID iid, void **p) = 0;
};

struct WgcIGraphicsCaptureItemInterop : public IUnknown {
    virtual HRESULT STDMETHODCALLTYPE CreateForWindow(HWND window, REFIID riid, void **result) = 0;
    virtual HRESULT STDMETHODCALLTYPE CreateForMonitor(HMONITOR monitor, REFIID riid, void **result) = 0;
};

struct WgcIGraphicsCaptureItem : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE get_DisplayName(WgcHString *value) = 0;
    virtual HRESULT STDMETHODCALLTYPE get_Size(WgcSizeInt32 *value) = 0;
    virtual HRESULT STDMETHODCALLTYPE add_Closed(WgcITypedEventHandler *handler, WgcEventToken *token) = 0;
    virtual HRESULT STDMETHODCALLTYPE remove_Closed(WgcEventToken token) = 0;
};

struct WgcIDirect3D11CaptureFrame : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE get_Surface(WgcIInspectable **value) = 0;
    virtual HRESULT STDMETHODCALLTYPE get_SystemRelativeTime(int64_t *value) = 0;
    virtual HRESULT STDMETHODCALLTYPE get_ContentSize(WgcSizeInt32 *value) = 0;
};

struct WgcIGraphicsCaptureSession : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE StartCapture(void) = 0;
};

struct WgcIGraphicsCaptureSession2 : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE get_IsCursorCaptureEnabled(unsigned char *value) = 0;
    virtual HRESULT STDMETHODCALLTYPE put_IsCursorCaptureEnabled(unsigned char value) = 0;
};

struct WgcIGraphicsCaptureSession3 : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE get_IsBorderRequired(unsigned char *value) = 0;
    virtual HRESULT STDMETHODCALLTYPE put_IsBorderRequired(unsigned char value) = 0;
};

struct WgcIGraphicsCaptureSessionStatics : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE IsSupported(unsigned char *result) = 0;
};

struct WgcIAsyncInfo : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE get_Id(uint32_t *id) = 0;
    virtual HRESULT STDMETHODCALLTYPE get_Status(int32_t *status) = 0;
    virtual HRESULT STDMETHODCALLTYPE get_ErrorCode(HRESULT *errorCode) = 0;
    virtual HRESULT STDMETHODCALLTYPE Cancel(void) = 0;
    virtual HRESULT STDMETHODCALLTYPE Close(void) = 0;
};

struct WgcIAsyncOperationInt32 : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE put_Completed(void *handler) = 0;
    virtual HRESULT STDMETHODCALLTYPE get_Completed(void **result) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetResults(int32_t *result) = 0;
};

struct WgcIGraphicsCaptureAccessStatics : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE RequestAccessAsync(
        int32_t request, WgcIAsyncOperationInt32 **operation) = 0;
};

struct WgcIDirect3D11CaptureFramePool : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE Recreate(
        WgcIInspectable *device, int32_t pixelFormat, int32_t numberOfBuffers, WgcSizeInt32 size) = 0;
    virtual HRESULT STDMETHODCALLTYPE TryGetNextFrame(WgcIDirect3D11CaptureFrame **result) = 0;
    virtual HRESULT STDMETHODCALLTYPE add_FrameArrived(WgcITypedEventHandler *handler, WgcEventToken *token) = 0;
    virtual HRESULT STDMETHODCALLTYPE remove_FrameArrived(WgcEventToken token) = 0;
    virtual HRESULT STDMETHODCALLTYPE CreateCaptureSession(
        WgcIGraphicsCaptureItem *item, WgcIGraphicsCaptureSession **result) = 0;
    virtual HRESULT STDMETHODCALLTYPE get_DispatcherQueue(void **value) = 0;
};

struct WgcIDirect3D11CaptureFramePoolStatics2 : public WgcIInspectable {
    virtual HRESULT STDMETHODCALLTYPE CreateFreeThreaded(
        WgcIInspectable *device, int32_t pixelFormat, int32_t numberOfBuffers,
        WgcSizeInt32 size, WgcIDirect3D11CaptureFramePool **result) = 0;
};

static const IID RC_IID_IUnknown =
    {0x00000000, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};
static const IID RC_IID_IAgileObject =
    {0x94ea2b94, 0xe9cc, 0x49e0, {0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90}};
static const IID RC_IID_IClosable =
    {0x30d5a829, 0x7fa4, 0x4026, {0x83, 0xbb, 0xd7, 0x5b, 0xae, 0x4e, 0xa9, 0x9e}};
static const IID RC_IID_ID3D11Multithread =
    {0x9B7E4E00, 0x342C, 0x4106, {0xA1, 0x9F, 0x4F, 0x27, 0x04, 0xF6, 0x89, 0xF0}};
static const IID RC_IID_IDirect3DDevice =
    {0xa37624ab, 0x8d5f, 0x4650, {0x9d, 0x3e, 0x9e, 0xae, 0x3d, 0x9b, 0xc6, 0x70}};
static const IID RC_IID_IDirect3DDxgiInterfaceAccess =
    {0xA9B3D012, 0x3DF2, 0x4EE3, {0xB8, 0xD1, 0x86, 0x95, 0xF4, 0x57, 0xD3, 0xC1}};
static const IID RC_IID_IGraphicsCaptureItemInterop =
    {0x3628E81B, 0x3CAC, 0x4C60, {0xB7, 0xF4, 0x23, 0xCE, 0x0E, 0x0C, 0x33, 0x56}};
static const IID RC_IID_IGraphicsCaptureItem =
    {0x79c3f95b, 0x31f7, 0x4ec2, {0xa4, 0x64, 0x63, 0x2e, 0xf5, 0xd3, 0x07, 0x60}};
static const IID RC_IID_IDirect3D11CaptureFramePoolStatics2 =
    {0x589b103f, 0x6bbc, 0x5df5, {0xa9, 0x91, 0x02, 0xe2, 0x8b, 0x3b, 0x66, 0xd5}};
static const IID RC_IID_IGraphicsCaptureSession2 =
    {0x2c39ae40, 0x7d2e, 0x5044, {0x80, 0x4e, 0x8b, 0x67, 0x99, 0xd4, 0xcf, 0x9e}};
static const IID RC_IID_IGraphicsCaptureSession3 =
    {0xf2cdd966, 0x22ae, 0x5ea1, {0x95, 0x96, 0x3a, 0x28, 0x93, 0x44, 0xc3, 0xbe}};
static const IID RC_IID_IGraphicsCaptureSessionStatics =
    {0x2224a540, 0x5974, 0x49aa, {0xb2, 0x32, 0x08, 0x82, 0x53, 0x6f, 0x4c, 0xb5}};
static const IID RC_IID_IGraphicsCaptureAccessStatics =
    {0x743ed370, 0x06ec, 0x5040, {0xa5, 0x8a, 0x90, 0x1f, 0x0f, 0x75, 0x70, 0x95}};
static const IID RC_IID_IAsyncInfo =
    {0x00000036, 0x0000, 0x0000, {0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46}};
static const IID RC_IID_FrameArrivedHandler =
    {0x51a947f7, 0x79cf, 0x5a3e, {0xa3, 0xa5, 0x12, 0x89, 0xcf, 0xa6, 0xdf, 0xe8}};
static const IID RC_IID_ClosedHandler =
    {0xe9c610c0, 0xa68c, 0x5bd9, {0x80, 0x21, 0x85, 0x89, 0x34, 0x6e, 0xee, 0xe2}};

struct RC_Request {
    uint64_t hwnd;
    uint32_t flags;
    uint32_t reserved;
};

struct RC_Response {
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
};

struct WgcSlot {
    LONG refs;
    SRWLOCK lock;
    SRWLOCK resizeLock; /* Lock order: resizeLock before lock */
    LONG gen;
    LONG closed;
    uint64_t frameId;
    uint64_t lastCopiedFrameId;
    WgcSizeInt32 poolSize;
    WgcIDirect3D11CaptureFrame *latest;
    WgcIInspectable *rtDev;
    WgcIGraphicsCaptureItem *item;
    WgcIDirect3D11CaptureFramePool *pool;
    WgcIGraphicsCaptureSession *session;
    WgcEventToken closedToken;
    WgcEventToken frameToken;
    ID3D11Texture2D *stageTex;
    int sw, sh;
    DXGI_FORMAT sf;
};

struct SlotState {
    bool used;
    HWND hwnd;
    HANDLE shHandle;
    ID3D11Texture2D *sharedTex;
    ID3D11Texture2D *stageTex;
    int sw, sh;
    DXGI_FORMAT sf;
    HANDLE hMap;
    uint8_t *view;
    size_t viewBytes;
    uint32_t shmEpoch;
    int lastW, lastH;
    int lastMode; /* 0 = none, 1 = DWM, 2 = WGC */
    ULONGLONG lastDwmUpdate;
    bool hasFrame;
    uint64_t seq;
    uint64_t lastUsedTick;
    WgcSlot *wgc;
};

static PFN_DwmGetDxSharedSurface pGetSurf = NULL;
static PFN_DwmGetWindowAttribute pDwmGetWinAttr = NULL;
static bool g_dwmAttrTried = false;
static ID3D11Device *g_dev = NULL;
static ID3D11DeviceContext *g_ctx = NULL;
static LUID g_luid = {};
static SlotState g_slots[RC_MAX_SLOTS];
static uint32_t g_globalEpoch = 1;
static uint64_t g_totalSkips = 0;
static uint64_t g_totalCopies = 0;

/* Shared WGC runtime & single device */
static bool g_wgcRtTried = false;
static bool g_wgcRtReady = false;
static bool g_wgcUnsupported = false;
static bool g_wgcBorderlessTried = false;
static PFN_RoInitialize pRoInitialize = NULL;
static PFN_RoGetActivationFactory pRoGetActivationFactory = NULL;
static PFN_WindowsCreateStringReference pWinCreateStrRef = NULL;
static PFN_CreateDirect3D11DeviceFromDXGIDevice pCreateD3D11FromDXGI = NULL;
static ID3D11Device *g_wgcDev = NULL;
static ID3D11DeviceContext *g_wgcCtx = NULL;
static WgcIInspectable *g_wgcRtDev = NULL;

static void wgc_close_obj(IUnknown *obj) {
    if (!obj) return;
    WgcIClosable *c = NULL;
    if (SUCCEEDED(obj->QueryInterface(RC_IID_IClosable, (void **)&c)) && c) {
        c->Close();
        c->Release();
    }
}

static bool acquire_exclusive_timeout(SRWLOCK *lock, DWORD timeoutMs) {
    DWORD start = GetTickCount();
    for (;;) {
        if (TryAcquireSRWLockExclusive(lock))
            return true;
        if (GetTickCount() - start >= timeoutMs)
            return false;
        Sleep(1);
    }
}

static bool acquire_shared_timeout(SRWLOCK *lock, DWORD timeoutMs) {
    DWORD start = GetTickCount();
    for (;;) {
        if (TryAcquireSRWLockShared(lock))
            return true;
        if (GetTickCount() - start >= timeoutMs)
            return false;
        Sleep(1);
    }
}

static void wgc_slot_addref(WgcSlot *ws) {
    InterlockedIncrement(&ws->refs);
}

static void wgc_slot_release(WgcSlot *ws) {
    if (InterlockedDecrement(&ws->refs) == 0) {
        if (ws->latest) { wgc_close_obj(ws->latest); ws->latest->Release(); ws->latest = NULL; }
        if (ws->stageTex) { ws->stageTex->Release(); ws->stageTex = NULL; }
        if (ws->session) { ws->session->Release(); ws->session = NULL; }
        if (ws->pool) { ws->pool->Release(); ws->pool = NULL; }
        if (ws->item) { ws->item->Release(); ws->item = NULL; }
        if (ws->rtDev) { ws->rtDev->Release(); ws->rtDev = NULL; }
        delete ws;
    }
}

static void release_slot_wgc(SlotState *s) {
    WgcSlot *ws = s->wgc;
    if (!ws) return;
    s->wgc = NULL;
    if (s->lastMode == 2) {
        s->hasFrame = false;
        s->lastMode = 0;
    }

    WgcIDirect3D11CaptureFrame *oldLatest = NULL;
    if (!acquire_exclusive_timeout(&ws->lock, 2000)) {
        InterlockedIncrement(&ws->gen);
    } else {
        ws->gen++;
        oldLatest = ws->latest;
        ws->latest = NULL;
        ws->closed = 0;
        ReleaseSRWLockExclusive(&ws->lock);
    }

    if (ws->item && ws->closedToken.value != 0) {
        ws->item->remove_Closed(ws->closedToken);
        ws->closedToken.value = 0;
    }
    if (ws->pool && ws->frameToken.value != 0) {
        ws->pool->remove_FrameArrived(ws->frameToken);
        ws->frameToken.value = 0;
    }
    if (oldLatest) {
        wgc_close_obj(oldLatest);
        oldLatest->Release();
    }
    if (ws->session) {
        wgc_close_obj(ws->session);
        ws->session->Release();
        ws->session = NULL;
    }
    if (ws->pool) {
        wgc_close_obj(ws->pool);
        ws->pool->Release();
        ws->pool = NULL;
    }
    if (ws->item) {
        ws->item->Release();
        ws->item = NULL;
    }
    if (ws->rtDev) {
        ws->rtDev->Release();
        ws->rtDev = NULL;
    }
    if (ws->stageTex) {
        ws->stageTex->Release();
        ws->stageTex = NULL;
    }
    ws->sw = ws->sh = 0;
    ws->sf = DXGI_FORMAT_UNKNOWN;
    wgc_slot_release(ws);
}

static void drop_all_wgc() {
    for (int i = 0; i < RC_MAX_SLOTS; i++)
        release_slot_wgc(&g_slots[i]);
    if (g_wgcRtDev) { g_wgcRtDev->Release(); g_wgcRtDev = NULL; }
    if (g_wgcCtx) { g_wgcCtx->Release(); g_wgcCtx = NULL; }
    if (g_wgcDev) { g_wgcDev->Release(); g_wgcDev = NULL; }
}

static void release_slot_d3d(SlotState *s) {
    if (s->sharedTex) { s->sharedTex->Release(); s->sharedTex = NULL; }
    s->shHandle = NULL;
    if (s->stageTex) { s->stageTex->Release(); s->stageTex = NULL; }
    s->sw = s->sh = 0;
    s->sf = DXGI_FORMAT_UNKNOWN;
    s->lastDwmUpdate = 0;
    if (s->lastMode == 1) {
        s->hasFrame = false;
        s->lastMode = 0;
    }
}

static void drop_all_d3d() {
    for (int i = 0; i < RC_MAX_SLOTS; i++)
        release_slot_d3d(&g_slots[i]);
    if (g_ctx) { g_ctx->Release(); g_ctx = NULL; }
    if (g_dev) { g_dev->Release(); g_dev = NULL; }
    g_luid = {};
}

static bool ensure_device(LUID luid) {
    if (g_dev && g_luid.LowPart == luid.LowPart && g_luid.HighPart == luid.HighPart)
        return true;
    drop_all_wgc();
    drop_all_d3d();
    IDXGIFactory1 *factory = NULL;
    if (FAILED(CreateDXGIFactory1(__uuidof(IDXGIFactory1), (void **)&factory)))
        return false;
    IDXGIAdapter1 *adapter = NULL;
    IDXGIAdapter1 *chosen = NULL;
    for (UINT i = 0; SUCCEEDED(factory->EnumAdapters1(i, &adapter)); i++) {
        DXGI_ADAPTER_DESC1 desc;
        adapter->GetDesc1(&desc);
        if (!chosen && desc.AdapterLuid.LowPart == luid.LowPart && desc.AdapterLuid.HighPart == luid.HighPart)
            chosen = adapter;
        else
            adapter->Release();
    }
    factory->Release();
    if (!chosen)
        return false;
    D3D_FEATURE_LEVEL fl;
    HRESULT hr = D3D11CreateDevice(chosen, D3D_DRIVER_TYPE_UNKNOWN, NULL,
                                   D3D11_CREATE_DEVICE_BGRA_SUPPORT, NULL, 0, D3D11_SDK_VERSION,
                                   &g_dev, &fl, &g_ctx);
    chosen->Release();
    if (FAILED(hr))
        return false;
    g_luid = luid;
    return true;
}

static bool is_readable(const D3D11_TEXTURE2D_DESC &td) {
    if (td.SampleDesc.Count != 1)
        return false;
    DXGI_FORMAT f = td.Format;
    return f == DXGI_FORMAT_B8G8R8A8_UNORM || f == DXGI_FORMAT_B8G8R8A8_UNORM_SRGB ||
           f == DXGI_FORMAT_B8G8R8A8_TYPELESS || f == DXGI_FORMAT_B8G8R8X8_UNORM ||
           f == DXGI_FORMAT_B8G8R8X8_UNORM_SRGB || f == DXGI_FORMAT_B8G8R8X8_TYPELESS;
}

static bool ensure_stage(SlotState *s, const D3D11_TEXTURE2D_DESC &like, int w, int h) {
    /* Grow-only staging texture */
    if (s->stageTex && s->sw >= w && s->sh >= h && s->sf == like.Format)
        return true;
    if (s->stageTex) {
        s->stageTex->Release();
        s->stageTex = NULL;
    }
    D3D11_TEXTURE2D_DESC sd = like;
    sd.Width = (UINT)w;
    sd.Height = (UINT)h;
    sd.MipLevels = 1;
    sd.ArraySize = 1;
    sd.SampleDesc.Count = 1;
    sd.SampleDesc.Quality = 0;
    sd.Usage = D3D11_USAGE_STAGING;
    sd.BindFlags = 0;
    sd.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    sd.MiscFlags = 0;
    if (FAILED(g_dev->CreateTexture2D(&sd, NULL, &s->stageTex)))
        return false;
    s->sw = w;
    s->sh = h;
    s->sf = like.Format;
    return true;
}

static bool ensure_slot_shm(int idx, SlotState *s, size_t needBytes) {
    if (s->view && s->viewBytes >= needBytes)
        return true;
    if (s->view) { UnmapViewOfFile(s->view); s->view = NULL; }
    if (s->hMap) { CloseHandle(s->hMap); s->hMap = NULL; }
    s->viewBytes = 0;

    HANDLE hMap = NULL;
    uint32_t epoch = 0;
    DWORD sizeHigh = (DWORD)((uint64_t)needBytes >> 32);
    DWORD sizeLow = (DWORD)((uint64_t)needBytes & 0xFFFFFFFFu);
    for (int attempt = 0; attempt < 16; attempt++) {
        epoch = g_globalEpoch++;
        if (epoch == 0) epoch = g_globalEpoch++;
        char name[128];
        snprintf(name, sizeof(name), "Local\\PTCGPB_CapSlot_%d_%u", idx, epoch);
        hMap = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE,
                                  sizeHigh, sizeLow, name);
        if (!hMap)
            return false;
        if (GetLastError() == ERROR_ALREADY_EXISTS) {
            CloseHandle(hMap);
            hMap = NULL;
            continue;
        }
        break;
    }
    if (!hMap)
        return false;
    uint8_t *view = (uint8_t *)MapViewOfFile(hMap, FILE_MAP_ALL_ACCESS, 0, 0, needBytes);
    if (!view) {
        CloseHandle(hMap);
        return false;
    }
    s->hMap = hMap;
    s->view = view;
    s->viewBytes = needBytes;
    s->shmEpoch = epoch;
    memset(s->view, 0, RC_SLOT_HDR_BYTES);
    return true;
}

static int find_or_alloc_slot(HWND hwnd) {
    int freeIdx = -1;
    int oldestIdx = 0;
    uint64_t oldestTick = UINT64_MAX;
    for (int i = 0; i < RC_MAX_SLOTS; i++) {
        if (g_slots[i].used && g_slots[i].hwnd == hwnd)
            return i;
        if (!g_slots[i].used && freeIdx < 0)
            freeIdx = i;
        if (g_slots[i].used && g_slots[i].lastUsedTick < oldestTick) {
            oldestTick = g_slots[i].lastUsedTick;
            oldestIdx = i;
        }
    }
    int idx = (freeIdx >= 0) ? freeIdx : oldestIdx;
    SlotState *s = &g_slots[idx];
    release_slot_wgc(s);
    release_slot_d3d(s);
    if (s->view) { UnmapViewOfFile(s->view); s->view = NULL; }
    if (s->hMap) { CloseHandle(s->hMap); s->hMap = NULL; }
    memset(s, 0, sizeof(*s));
    s->used = true;
    s->hwnd = hwnd;
    return idx;
}

/* ---------------- Windows.Graphics.Capture implementation ---------------- */

static bool load_wgc_runtime() {
    if (g_wgcRtTried)
        return g_wgcRtReady;
    g_wgcRtTried = true;

    HMODULE hCombase = LoadLibraryA("combase.dll");
    HMODULE hD3d11 = LoadLibraryA("d3d11.dll");
    if (!hCombase || !hD3d11) {
        g_wgcUnsupported = true;
        return false;
    }
    pRoInitialize = (PFN_RoInitialize)(void *)GetProcAddress(hCombase, "RoInitialize");
    pRoGetActivationFactory = (PFN_RoGetActivationFactory)(void *)GetProcAddress(hCombase, "RoGetActivationFactory");
    pWinCreateStrRef = (PFN_WindowsCreateStringReference)(void *)GetProcAddress(hCombase, "WindowsCreateStringReference");
    pCreateD3D11FromDXGI = (PFN_CreateDirect3D11DeviceFromDXGIDevice)(void *)GetProcAddress(hD3d11, "CreateDirect3D11DeviceFromDXGIDevice");
    if (!pRoInitialize || !pRoGetActivationFactory || !pWinCreateStrRef || !pCreateD3D11FromDXGI) {
        g_wgcUnsupported = true;
        return false;
    }

    /* RO_INIT_MULTITHREADED = 1. RPC_E_CHANGED_MODE is fine if already initialized. */
    pRoInitialize(1);
    g_wgcRtReady = true;
    return true;
}

static HRESULT wgc_get_factory(const wchar_t *className, REFIID iid, void **out) {
    *out = NULL;
    WgcHStringHeader hdr = {};
    WgcHString hs = NULL;
    UINT32 len = (UINT32)wcslen(className);
    HRESULT hr = pWinCreateStrRef(className, len, &hdr, &hs);
    if (FAILED(hr))
        return hr;
    return pRoGetActivationFactory(hs, iid, out);
}

static bool ensure_wgc_device() {
    if (g_wgcDev && g_wgcCtx && g_wgcRtDev)
        return true;
    drop_all_wgc();
    if (!load_wgc_runtime())
        return false;

    WgcIGraphicsCaptureSessionStatics *statics = NULL;
    HRESULT hr = wgc_get_factory(L"Windows.Graphics.Capture.GraphicsCaptureSession",
                                 RC_IID_IGraphicsCaptureSessionStatics, (void **)&statics);
    if (FAILED(hr) || !statics) {
        g_wgcUnsupported = true;
        return false;
    }
    unsigned char supported = 0;
    hr = statics->IsSupported(&supported);
    statics->Release();
    if (FAILED(hr) || !supported) {
        g_wgcUnsupported = true;
        return false;
    }

    D3D_FEATURE_LEVEL fl;
    hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL,
                           D3D11_CREATE_DEVICE_BGRA_SUPPORT, NULL, 0, D3D11_SDK_VERSION,
                           &g_wgcDev, &fl, &g_wgcCtx);
    if (FAILED(hr) || !g_wgcDev || !g_wgcCtx) {
        drop_all_wgc();
        return false;
    }

    WgcID3D11Multithread *mt = NULL;
    if (SUCCEEDED(g_wgcCtx->QueryInterface(RC_IID_ID3D11Multithread, (void **)&mt)) && mt) {
        mt->SetMultithreadProtected(TRUE);
        mt->Release();
    }

    IDXGIDevice *dxgi = NULL;
    hr = g_wgcDev->QueryInterface(__uuidof(IDXGIDevice), (void **)&dxgi);
    if (FAILED(hr) || !dxgi) {
        drop_all_wgc();
        return false;
    }
    IUnknown *insp = NULL;
    hr = pCreateD3D11FromDXGI(dxgi, &insp);
    dxgi->Release();
    if (FAILED(hr) || !insp) {
        drop_all_wgc();
        return false;
    }
    hr = insp->QueryInterface(RC_IID_IDirect3DDevice, (void **)&g_wgcRtDev);
    insp->Release();
    if (FAILED(hr) || !g_wgcRtDev) {
        drop_all_wgc();
        return false;
    }
    return true;
}

static bool ensure_wgc_stage(WgcSlot *ws, const D3D11_TEXTURE2D_DESC &like, int w, int h) {
    if (ws->stageTex && ws->sw >= w && ws->sh >= h && ws->sf == like.Format)
        return true;
    if (ws->stageTex) {
        ws->stageTex->Release();
        ws->stageTex = NULL;
    }
    D3D11_TEXTURE2D_DESC sd = like;
    sd.Width = (UINT)w;
    sd.Height = (UINT)h;
    sd.MipLevels = 1;
    sd.ArraySize = 1;
    sd.SampleDesc.Count = 1;
    sd.SampleDesc.Quality = 0;
    sd.Usage = D3D11_USAGE_STAGING;
    sd.BindFlags = 0;
    sd.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    sd.MiscFlags = 0;
    if (FAILED(g_wgcDev->CreateTexture2D(&sd, NULL, &ws->stageTex)))
        return false;
    ws->sw = w;
    ws->sh = h;
    ws->sf = like.Format;
    return true;
}

struct WgcHandler : public WgcITypedEventHandler {
    LONG refCount;
    IID handlerIid;
    WgcSlot *ws;
    LONG gen;
    bool isFrameArrived;

    WgcHandler(const IID &iid, WgcSlot *slot, LONG sessionGen, bool frameArrived)
        : refCount(1), handlerIid(iid), ws(slot), gen(sessionGen), isFrameArrived(frameArrived) {
        wgc_slot_addref(ws);
    }

    virtual ~WgcHandler() {
        if (ws) wgc_slot_release(ws);
    }

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (!ppv) return E_POINTER;
        if (IsEqualIID(riid, RC_IID_IUnknown) || IsEqualIID(riid, handlerIid) || IsEqualIID(riid, RC_IID_IAgileObject)) {
            *ppv = static_cast<WgcITypedEventHandler *>(this);
            AddRef();
            return S_OK;
        }
        *ppv = NULL;
        return E_NOINTERFACE;
    }

    ULONG STDMETHODCALLTYPE AddRef(void) override {
        return (ULONG)InterlockedIncrement(&refCount);
    }

    ULONG STDMETHODCALLTYPE Release(void) override {
        ULONG r = (ULONG)InterlockedDecrement(&refCount);
        if (r == 0)
            delete this;
        return r;
    }

    HRESULT STDMETHODCALLTYPE Invoke(void *sender, void *) override {
        if (!isFrameArrived) {
            if (acquire_exclusive_timeout(&ws->lock, 500)) {
                if (gen == ws->gen)
                    ws->closed = 1;
                ReleaseSRWLockExclusive(&ws->lock);
            }
            return S_OK;
        }

        WgcIDirect3D11CaptureFramePool *pool = static_cast<WgcIDirect3D11CaptureFramePool *>(sender);
        if (!pool)
            return S_OK;

        WgcIDirect3D11CaptureFrame *newest = NULL;
        for (;;) {
            WgcIDirect3D11CaptureFrame *f = NULL;
            if (FAILED(pool->TryGetNextFrame(&f)) || !f)
                break;
            if (newest) {
                wgc_close_obj(newest);
                newest->Release();
            }
            newest = f;
        }
        if (!newest)
            return S_OK;

        WgcSizeInt32 size = {0, 0};
        if (FAILED(newest->get_ContentSize(&size))) {
            wgc_close_obj(newest);
            newest->Release();
            return S_OK;
        }

        WgcIDirect3D11CaptureFrame *old = NULL;
        bool resized = false;
        if (!acquire_exclusive_timeout(&ws->lock, 500)) {
            wgc_close_obj(newest);
            newest->Release();
            return S_OK;
        }
        if (gen == ws->gen) {
            old = ws->latest;
            ws->latest = newest;
            ws->frameId++;
            if (size.Width != ws->poolSize.Width || size.Height != ws->poolSize.Height) {
                ws->poolSize = size;
                resized = true;
            }
        } else {
            old = newest;
        }
        ReleaseSRWLockExclusive(&ws->lock);

        if (old) {
            wgc_close_obj(old);
            old->Release();
        }

        if (resized) {
            AcquireSRWLockExclusive(&ws->resizeLock);
            AcquireSRWLockShared(&ws->lock);
            bool current = (gen == ws->gen);
            WgcSizeInt32 target = ws->poolSize;
            WgcIInspectable *rtDev = ws->rtDev;
            if (current && rtDev)
                rtDev->AddRef();
            else
                rtDev = NULL;
            ReleaseSRWLockShared(&ws->lock);

            if (current && rtDev && target.Width > 0 && target.Height > 0) {
                HRESULT hr = pool->Recreate(rtDev, WGC_PIXEL_FMT_BGRA8, WGC_BUFFERS, target);
                if (FAILED(hr)) {
                    AcquireSRWLockExclusive(&ws->lock);
                    if (gen == ws->gen && ws->poolSize.Width == target.Width && ws->poolSize.Height == target.Height)
                        ws->poolSize = {0, 0};
                    ReleaseSRWLockExclusive(&ws->lock);
                }
            }
            if (rtDev)
                rtDev->Release();
            ReleaseSRWLockExclusive(&ws->resizeLock);
        }
        return S_OK;
    }
};

static bool wgc_start_slot(SlotState *s, HWND hwnd) {
    release_slot_wgc(s);
    if (!ensure_wgc_device())
        return false;

    WgcSlot *ws = new WgcSlot();
    memset(ws, 0, sizeof(*ws));
    ws->refs = 1;
    InitializeSRWLock(&ws->lock);
    InitializeSRWLock(&ws->resizeLock);
    ws->gen = 1;
    ws->rtDev = g_wgcRtDev;
    ws->rtDev->AddRef();
    s->wgc = ws;

    WgcIGraphicsCaptureItemInterop *interop = NULL;
    HRESULT hr = wgc_get_factory(L"Windows.Graphics.Capture.GraphicsCaptureItem",
                                 RC_IID_IGraphicsCaptureItemInterop, (void **)&interop);
    if (FAILED(hr) || !interop) {
        release_slot_wgc(s);
        return false;
    }
    hr = interop->CreateForWindow(hwnd, RC_IID_IGraphicsCaptureItem, (void **)&ws->item);
    interop->Release();
    if (FAILED(hr) || !ws->item) {
        release_slot_wgc(s);
        return false;
    }

    WgcSizeInt32 size = {0, 0};
    hr = ws->item->get_Size(&size);
    if (FAILED(hr) || size.Width < 2 || size.Height < 2) {
        release_slot_wgc(s);
        return false;
    }
    ws->poolSize = size;
    LONG gen = ws->gen;

    WgcHandler *closedHandler = new WgcHandler(RC_IID_ClosedHandler, ws, gen, false);
    hr = ws->item->add_Closed(closedHandler, &ws->closedToken);
    closedHandler->Release();
    if (FAILED(hr)) {
        release_slot_wgc(s);
        return false;
    }

    WgcIDirect3D11CaptureFramePoolStatics2 *poolStatics = NULL;
    hr = wgc_get_factory(L"Windows.Graphics.Capture.Direct3D11CaptureFramePool",
                         RC_IID_IDirect3D11CaptureFramePoolStatics2, (void **)&poolStatics);
    if (FAILED(hr) || !poolStatics) {
        release_slot_wgc(s);
        return false;
    }
    hr = poolStatics->CreateFreeThreaded(ws->rtDev, WGC_PIXEL_FMT_BGRA8, WGC_BUFFERS, size, &ws->pool);
    poolStatics->Release();
    if (FAILED(hr) || !ws->pool) {
        release_slot_wgc(s);
        return false;
    }

    WgcHandler *frameHandler = new WgcHandler(RC_IID_FrameArrivedHandler, ws, gen, true);
    hr = ws->pool->add_FrameArrived(frameHandler, &ws->frameToken);
    frameHandler->Release();
    if (FAILED(hr)) {
        release_slot_wgc(s);
        return false;
    }

    hr = ws->pool->CreateCaptureSession(ws->item, &ws->session);
    if (FAILED(hr) || !ws->session) {
        release_slot_wgc(s);
        return false;
    }

    WgcIGraphicsCaptureSession2 *sess2 = NULL;
    if (SUCCEEDED(ws->session->QueryInterface(RC_IID_IGraphicsCaptureSession2, (void **)&sess2)) && sess2) {
        sess2->put_IsCursorCaptureEnabled(0);
        sess2->Release();
    }
    WgcIGraphicsCaptureSession3 *sess3 = NULL;
    if (SUCCEEDED(ws->session->QueryInterface(RC_IID_IGraphicsCaptureSession3, (void **)&sess3)) && sess3) {
        if (!g_wgcBorderlessTried) {
            g_wgcBorderlessTried = true;
            WgcIGraphicsCaptureAccessStatics *accessStatics = NULL;
            if (SUCCEEDED(wgc_get_factory(L"Windows.Graphics.Capture.GraphicsCaptureAccess",
                                          RC_IID_IGraphicsCaptureAccessStatics,
                                          (void **)&accessStatics)) && accessStatics) {
                WgcIAsyncOperationInt32 *op = NULL;
                if (SUCCEEDED(accessStatics->RequestAccessAsync(0 /* Borderless */, &op)) && op) {
                    WgcIAsyncInfo *info = NULL;
                    if (SUCCEEDED(op->QueryInterface(RC_IID_IAsyncInfo, (void **)&info)) && info) {
                        DWORD t0 = GetTickCount();
                        int32_t st = 0;
                        while (SUCCEEDED(info->get_Status(&st)) && st == 0) {
                            if (GetTickCount() - t0 >= 500) {
                                info->Cancel();
                                break;
                            }
                            Sleep(5);
                        }
                        if (st == 1) {
                            int32_t capStatus = 0;
                            op->GetResults(&capStatus);
                        }
                        info->Close();
                        info->Release();
                    }
                    op->Release();
                }
                accessStatics->Release();
            }
        }
        sess3->put_IsBorderRequired(0);
        sess3->Release();
    }

    hr = ws->session->StartCapture();
    if (FAILED(hr)) {
        release_slot_wgc(s);
        return false;
    }
    return true;
}

static void wgc_return_frame(WgcSlot *ws, LONG gen, WgcIDirect3D11CaptureFrame *frame) {
    if (!frame) return;
    if (acquire_exclusive_timeout(&ws->lock, 500)) {
        if (gen == ws->gen && !ws->latest)
            ws->latest = frame;
        else {
            wgc_close_obj(frame);
            frame->Release();
        }
        ReleaseSRWLockExclusive(&ws->lock);
    } else {
        wgc_close_obj(frame);
        frame->Release();
    }
}

static void handle_capture_wgc(const RC_Request &req, RC_Response &resp) {
    memset(&resp, 0, sizeof(resp));
    HWND hwnd = (HWND)(uintptr_t)req.hwnd;
    if (!hwnd || !IsWindow(hwnd)) {
        resp.lastErr = 1;
        return;
    }
    if (g_wgcUnsupported) {
        resp.lastErr = 10;
        return;
    }

    RECT cr;
    if (!GetClientRect(hwnd, &cr)) {
        resp.lastErr = 17;
        return;
    }
    int w = cr.right - cr.left;
    int h = cr.bottom - cr.top;
    if (w < 2 || h < 2 || w > 16384 || h > 16384) {
        resp.lastErr = 1;
        return;
    }

    int slotIdx = find_or_alloc_slot(hwnd);
    SlotState *s = &g_slots[slotIdx];
    s->lastUsedTick = GetTickCount64();

    int stride = w * 4;
    size_t needBytes = RC_SLOT_HDR_BYTES + (size_t)stride * (size_t)h;
    if (!ensure_slot_shm(slotIdx, s, needBytes)) {
        resp.lastErr = 23;
        return;
    }

    bool needStart = (!s->wgc || !s->wgc->session || !g_wgcDev || !g_wgcCtx);
    if (!needStart) {
        if (!acquire_shared_timeout(&s->wgc->lock, 1000)) {
            resp.lastErr = 19;
            return;
        }
        needStart = (s->wgc->closed != 0);
        ReleaseSRWLockShared(&s->wgc->lock);
    }
    if (needStart) {
        if (!wgc_start_slot(s, hwnd)) {
            resp.lastErr = g_wgcUnsupported ? 10 : 11;
            return;
        }
    }

    WgcSlot *ws = s->wgc;
    DWORD startTick = GetTickCount();
    for (;;) {
        if (!acquire_shared_timeout(&ws->lock, 1000)) {
            resp.lastErr = 19;
            return;
        }
        bool have = (ws->latest != NULL);
        ReleaseSRWLockShared(&ws->lock);
        if (have)
            break;
        if (GetTickCount() - startTick >= 500) {
            resp.lastErr = 12;
            return;
        }
        Sleep(5);
    }

    /* Zero-copy skip if no newer WGC frame arrived since the last copy */
    if (!(req.flags & RC_FLAG_FORCE_COPY) && s->hasFrame && s->lastMode == 2 && s->lastW == w && s->lastH == h) {
        if (acquire_shared_timeout(&ws->lock, 500)) {
            bool same = (ws->frameId != 0 && ws->frameId == ws->lastCopiedFrameId && ws->latest != NULL);
            ReleaseSRWLockShared(&ws->lock);
            if (same) {
                g_totalSkips++;
                s->seq++;
                resp.ok = 1;
                resp.slotIdx = slotIdx;
                resp.w = w;
                resp.h = h;
                resp.stride = stride;
                resp.shmEpoch = s->shmEpoch;
                resp.wasSkipped = 1;
                resp.seq = s->seq;
                resp.skipHits = g_totalSkips;
                resp.gpuCopies = g_totalCopies;
                return;
            }
        }
    }

    if (!g_dwmAttrTried) {
        g_dwmAttrTried = true;
        HMODULE hDwmapi = LoadLibraryA("dwmapi.dll");
        if (hDwmapi)
            pDwmGetWinAttr = (PFN_DwmGetWindowAttribute)(void *)GetProcAddress(hDwmapi, "DwmGetWindowAttribute");
    }

    RECT fb;
    POINT origin = {0, 0};
    bool gotFb = (pDwmGetWinAttr && SUCCEEDED(pDwmGetWinAttr(hwnd, RC_DWMWA_EXTENDED_FRAME_BOUNDS, &fb, sizeof(fb))));
    if ((!gotFb && !GetWindowRect(hwnd, &fb)) || !ClientToScreen(hwnd, &origin)) {
        resp.lastErr = 17;
        return;
    }
    int ox = origin.x - fb.left;
    int oy = origin.y - fb.top;

    if (!acquire_exclusive_timeout(&ws->lock, 1500)) {
        resp.lastErr = 19;
        return;
    }
    WgcIDirect3D11CaptureFrame *frame = ws->latest;
    ws->latest = NULL;
    uint64_t frameId = ws->frameId;
    LONG gen = ws->gen;
    ReleaseSRWLockExclusive(&ws->lock);

    if (!frame) {
        resp.lastErr = 12;
        return;
    }

    WgcSizeInt32 csz = {0, 0};
    WgcIInspectable *surf = NULL;
    WgcIDirect3DDxgiInterfaceAccess *access = NULL;
    ID3D11Texture2D *tex = NULL;
    D3D11_TEXTURE2D_DESC td = {};
    HRESULT hr = frame->get_ContentSize(&csz);
    if (SUCCEEDED(hr))
        hr = frame->get_Surface(&surf);
    if (SUCCEEDED(hr) && surf)
        hr = surf->QueryInterface(RC_IID_IDirect3DDxgiInterfaceAccess, (void **)&access);
    if (SUCCEEDED(hr) && access)
        hr = access->GetInterface(__uuidof(ID3D11Texture2D), (void **)&tex);
    if (access) access->Release();
    if (surf) surf->Release();

    if (FAILED(hr) || !tex) {
        wgc_return_frame(ws, gen, frame);
        resp.lastErr = 12;
        return;
    }

    tex->GetDesc(&td);
    int64_t fw = (csz.Width < (int32_t)td.Width) ? csz.Width : (int32_t)td.Width;
    int64_t fh = (csz.Height < (int32_t)td.Height) ? csz.Height : (int32_t)td.Height;
    if (!is_readable(td)) {
        tex->Release();
        wgc_return_frame(ws, gen, frame);
        resp.lastErr = 18;
        return;
    }
    if (ox < 0 || oy < 0 || (int64_t)ox + w > fw || (int64_t)oy + h > fh) {
        tex->Release();
        wgc_return_frame(ws, gen, frame);
        resp.lastErr = 13;
        return;
    }
    if (!ensure_wgc_stage(ws, td, w, h)) {
        tex->Release();
        wgc_return_frame(ws, gen, frame);
        if (g_wgcDev && FAILED(g_wgcDev->GetDeviceRemovedReason())) {
            drop_all_wgc();
            resp.lastErr = 16;
        } else {
            resp.lastErr = 14;
        }
        return;
    }

    D3D11_BOX box = {(UINT)ox, (UINT)oy, 0, (UINT)(ox + w), (UINT)(oy + h), 1};
    g_wgcCtx->CopySubresourceRegion(ws->stageTex, 0, 0, 0, 0, tex, 0, &box);
    tex->Release();

    if (FAILED(g_wgcDev->GetDeviceRemovedReason())) {
        wgc_return_frame(ws, gen, frame);
        drop_all_wgc();
        resp.lastErr = 16;
        return;
    }

    D3D11_MAPPED_SUBRESOURCE map;
    if (FAILED(g_wgcCtx->Map(ws->stageTex, 0, D3D11_MAP_READ, 0, &map))) {
        wgc_return_frame(ws, gen, frame);
        if (FAILED(g_wgcDev->GetDeviceRemovedReason())) {
            drop_all_wgc();
            resp.lastErr = 16;
        } else {
            resp.lastErr = 15;
        }
        return;
    }

    uint8_t *dst = s->view + RC_SLOT_HDR_BYTES;
    const uint8_t *src = (const uint8_t *)map.pData;
    for (int row = 0; row < h; row++)
        memcpy(dst + (size_t)row * stride, src + (size_t)row * map.RowPitch, (size_t)stride);
    g_wgcCtx->Unmap(ws->stageTex, 0);

    ws->lastCopiedFrameId = frameId;
    wgc_return_frame(ws, gen, frame);

    s->lastW = w;
    s->lastH = h;
    s->lastMode = 2;
    s->hasFrame = true;
    s->seq++;
    g_totalCopies++;

    resp.ok = 1;
    resp.slotIdx = slotIdx;
    resp.w = w;
    resp.h = h;
    resp.stride = stride;
    resp.shmEpoch = s->shmEpoch;
    resp.wasSkipped = 0;
    resp.seq = s->seq;
    resp.skipHits = g_totalSkips;
    resp.gpuCopies = g_totalCopies;
}

static void handle_capture(const RC_Request &req, RC_Response &resp) {
    memset(&resp, 0, sizeof(resp));
    HWND hwnd = (HWND)(uintptr_t)req.hwnd;
    if (!hwnd || !IsWindow(hwnd)) {
        resp.lastErr = 1;
        return;
    }
    if (!pGetSurf) {
        pGetSurf = (PFN_DwmGetDxSharedSurface)(void *)GetProcAddress(GetModuleHandleA("user32.dll"), "DwmGetDxSharedSurface");
        if (!pGetSurf) {
            resp.lastErr = 2;
            return;
        }
    }

    RECT cr;
    if (!GetClientRect(hwnd, &cr)) {
        resp.lastErr = 22;
        return;
    }
    int w = cr.right - cr.left;
    int h = cr.bottom - cr.top;
    if (w < 2 || h < 2 || w > 16384 || h > 16384) {
        resp.lastErr = 1;
        return;
    }

    HANDLE surface = NULL;
    LUID luid = {};
    ULONG fmt = 0, present = 0;
    ULONGLONG update = 0;
    if (!pGetSurf(hwnd, &surface, &luid, &fmt, &present, &update) || !surface) {
        resp.lastErr = 3;
        return;
    }
    if (!ensure_device(luid)) {
        resp.lastErr = 4;
        return;
    }

    int slotIdx = find_or_alloc_slot(hwnd);
    SlotState *s = &g_slots[slotIdx];
    s->lastUsedTick = GetTickCount64();

    int stride = w * 4;
    size_t needBytes = RC_SLOT_HDR_BYTES + (size_t)stride * (size_t)h;
    if (!ensure_slot_shm(slotIdx, s, needBytes)) {
        resp.lastErr = 23;
        return;
    }

    /* Skip GPU copy + PCIe readback if DWM surface handle, dimensions, and update counter are unchanged */
    if (!(req.flags & RC_FLAG_FORCE_COPY) &&
        s->hasFrame &&
        s->lastMode == 1 &&
        surface == s->shHandle &&
        update != 0 &&
        update == s->lastDwmUpdate &&
        s->lastW == w &&
        s->lastH == h) {
        g_totalSkips++;
        s->seq++;
        resp.ok = 1;
        resp.slotIdx = slotIdx;
        resp.w = w;
        resp.h = h;
        resp.stride = stride;
        resp.shmEpoch = s->shmEpoch;
        resp.wasSkipped = 1;
        resp.seq = s->seq;
        resp.skipHits = g_totalSkips;
        resp.gpuCopies = g_totalCopies;
        return;
    }

    if (surface != s->shHandle) {
        if (s->sharedTex) { s->sharedTex->Release(); s->sharedTex = NULL; }
        s->shHandle = NULL;
        HRESULT hr = g_dev->OpenSharedResource(surface, __uuidof(ID3D11Texture2D), (void **)&s->sharedTex);
        if (FAILED(hr) || !s->sharedTex) {
            s->hasFrame = false;
            s->lastDwmUpdate = 0;
            if (FAILED(g_dev->GetDeviceRemovedReason())) {
                drop_all_wgc();
                drop_all_d3d();
            }
            resp.lastErr = 5;
            return;
        }
        s->shHandle = surface;
    }

    RECT wr;
    POINT origin = {0, 0};
    if (!GetWindowRect(hwnd, &wr) || !ClientToScreen(hwnd, &origin)) {
        resp.lastErr = 22;
        return;
    }
    int ox = origin.x - wr.left;
    int oy = origin.y - wr.top;

    D3D11_TEXTURE2D_DESC td;
    s->sharedTex->GetDesc(&td);
    if (!is_readable(td)) {
        resp.lastErr = 9;
        return;
    }
    if (ox < 0 || oy < 0 || (int64_t)ox + w > (int64_t)td.Width || (int64_t)oy + h > (int64_t)td.Height) {
        resp.lastErr = 6;
        return;
    }
    if (!ensure_stage(s, td, w, h)) {
        if (FAILED(g_dev->GetDeviceRemovedReason())) {
            drop_all_wgc();
            drop_all_d3d();
        }
        resp.lastErr = 7;
        return;
    }

    IDXGIKeyedMutex *mutex = NULL;
    s->sharedTex->QueryInterface(__uuidof(IDXGIKeyedMutex), (void **)&mutex);
    if (mutex) {
        HRESULT hr = mutex->AcquireSync(0, 8);
        if (hr != S_OK) {
            if (hr == (HRESULT)WAIT_ABANDONED)
                mutex->ReleaseSync(0);
            mutex->Release();
            resp.lastErr = 20;
            return;
        }
    }
    D3D11_BOX box = {(UINT)ox, (UINT)oy, 0, (UINT)(ox + w), (UINT)(oy + h), 1};
    g_ctx->CopySubresourceRegion(s->stageTex, 0, 0, 0, 0, s->sharedTex, 0, &box);
    if (mutex) {
        mutex->ReleaseSync(0);
        mutex->Release();
    }

    D3D11_MAPPED_SUBRESOURCE map;
    if (FAILED(g_ctx->Map(s->stageTex, 0, D3D11_MAP_READ, 0, &map))) {
        if (FAILED(g_dev->GetDeviceRemovedReason())) {
            drop_all_wgc();
            drop_all_d3d();
        }
        resp.lastErr = 8;
        return;
    }
    uint8_t *dst = s->view + RC_SLOT_HDR_BYTES;
    const uint8_t *src = (const uint8_t *)map.pData;
    for (int row = 0; row < h; row++)
        memcpy(dst + (size_t)row * stride, src + (size_t)row * map.RowPitch, (size_t)stride);
    g_ctx->Unmap(s->stageTex, 0);

    s->lastW = w;
    s->lastH = h;
    s->lastMode = 1;
    s->lastDwmUpdate = update;
    s->hasFrame = true;
    s->seq++;
    g_totalCopies++;
    if (s->wgc)
        release_slot_wgc(s);

    resp.ok = 1;
    resp.slotIdx = slotIdx;
    resp.w = w;
    resp.h = h;
    resp.stride = stride;
    resp.shmEpoch = s->shmEpoch;
    resp.wasSkipped = 0;
    resp.seq = s->seq;
    resp.skipHits = g_totalSkips;
    resp.gpuCopies = g_totalCopies;
}

static void dispatch_capture(const RC_Request &req, RC_Response &resp) {
    if (req.flags & RC_FLAG_MODE_WGC)
        handle_capture_wgc(req, resp);
    else
        handle_capture(req, resp);
}

enum PipeState { PS_CONNECTING = 0, PS_READING = 1 };

struct PipeInst {
    HANDLE hPipe;
    HANDLE hEvent;
    HANDLE hWriteEvent;
    OVERLAPPED ov;
    PipeState state;
    RC_Request req;
};

static PipeInst g_pipes[RC_MAX_PIPES];

static bool arm_read(PipeInst &p);

static void reset_or_reconnect(PipeInst &p) {
    CancelIo(p.hPipe);
    DisconnectNamedPipe(p.hPipe);
    ResetEvent(p.hEvent);
    memset(&p.ov, 0, sizeof(p.ov));
    p.ov.hEvent = p.hEvent;
    BOOL fConn = ConnectNamedPipe(p.hPipe, &p.ov);
    DWORD err = GetLastError();
    if (fConn || err == ERROR_PIPE_CONNECTED) {
        p.state = PS_READING;
        arm_read(p);
    } else if (err == ERROR_IO_PENDING) {
        p.state = PS_CONNECTING;
    } else {
        p.state = PS_CONNECTING;
        ResetEvent(p.hEvent);
    }
}

static bool arm_read(PipeInst &p) {
    ResetEvent(p.hEvent);
    memset(&p.ov, 0, sizeof(p.ov));
    p.ov.hEvent = p.hEvent;
    DWORD cbRead = 0;
    BOOL ok = ReadFile(p.hPipe, &p.req, sizeof(p.req), &cbRead, &p.ov);
    if (ok) {
        p.state = PS_READING;
        SetEvent(p.hEvent);
        return true;
    }
    DWORD err = GetLastError();
    if (err == ERROR_IO_PENDING) {
        p.state = PS_READING;
        return true;
    }
    reset_or_reconnect(p);
    return false;
}

static bool write_response_bounded(PipeInst &p, const RC_Response &resp) {
    OVERLAPPED wov = {};
    wov.hEvent = p.hWriteEvent;
    ResetEvent(p.hWriteEvent);
    DWORD written = 0;
    BOOL ok = WriteFile(p.hPipe, &resp, sizeof(resp), &written, &wov);
    if (!ok) {
        if (GetLastError() != ERROR_IO_PENDING)
            return false;
        DWORD wr = WaitForSingleObject(p.hWriteEvent, 250);
        if (wr != WAIT_OBJECT_0) {
            CancelIo(p.hPipe);
            DWORD dummy = 0;
            GetOverlappedResult(p.hPipe, &wov, &dummy, TRUE);
            return false;
        }
        if (!GetOverlappedResult(p.hPipe, &wov, &written, FALSE))
            return false;
    }
    return written == sizeof(resp);
}

int WINAPI WinMain(HINSTANCE, HINSTANCE, LPSTR, int) {
    enable_dpi_awareness();
    HANDLE hSingle = CreateMutexA(NULL, FALSE, RC_SINGLE_MUTEX);
    if (hSingle && GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(hSingle);
        return 0;
    }

    g_globalEpoch = (((uint32_t)GetCurrentProcessId() * 2654435761u) ^ (uint32_t)GetTickCount()) | 1u;

    HANDLE hStop = CreateEventA(NULL, TRUE, FALSE, RC_STOP_EVENT);
    if (!hStop) {
        if (hSingle) CloseHandle(hSingle);
        return 1;
    }
    ResetEvent(hStop);

    int createdPipes = 0;
    for (int i = 0; i < RC_MAX_PIPES; i++) {
        g_pipes[i].hEvent = CreateEventA(NULL, TRUE, FALSE, NULL);
        g_pipes[i].hWriteEvent = CreateEventA(NULL, TRUE, FALSE, NULL);
        if (!g_pipes[i].hEvent || !g_pipes[i].hWriteEvent) {
            createdPipes = i;
            break;
        }
        g_pipes[i].hPipe = CreateNamedPipeA(
            rc_get_pipe_name(),
            PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
            PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT,
            RC_MAX_PIPES,
            sizeof(RC_Response),
            sizeof(RC_Request),
            0,
            NULL);
        if (g_pipes[i].hPipe == INVALID_HANDLE_VALUE) {
            CloseHandle(g_pipes[i].hEvent);
            CloseHandle(g_pipes[i].hWriteEvent);
            g_pipes[i].hEvent = NULL;
            g_pipes[i].hWriteEvent = NULL;
            createdPipes = i;
            break;
        }
        createdPipes = i + 1;
        reset_or_reconnect(g_pipes[i]);
    }
    if (createdPipes < RC_MAX_PIPES) {
        for (int i = 0; i < createdPipes; i++) {
            CancelIo(g_pipes[i].hPipe);
            CloseHandle(g_pipes[i].hPipe);
            CloseHandle(g_pipes[i].hEvent);
            CloseHandle(g_pipes[i].hWriteEvent);
        }
        CloseHandle(hStop);
        if (hSingle) CloseHandle(hSingle);
        return 1;
    }

    HANDLE waitHandles[RC_MAX_PIPES + 1];
    waitHandles[0] = hStop;
    for (int i = 0; i < RC_MAX_PIPES; i++)
        waitHandles[i + 1] = g_pipes[i].hEvent;

    for (;;) {
        DWORD wr = WaitForMultipleObjects(RC_MAX_PIPES + 1, waitHandles, FALSE, 250);
        if (wr == WAIT_OBJECT_0)
            break;
        if (wr == WAIT_TIMEOUT)
            continue;
        if (wr < WAIT_OBJECT_0 + 1 || wr > WAIT_OBJECT_0 + RC_MAX_PIPES)
            break;

        int idx = (int)(wr - WAIT_OBJECT_0 - 1);
        PipeInst &p = g_pipes[idx];
        DWORD cb = 0;

        if (p.state == PS_CONNECTING) {
            if (!GetOverlappedResult(p.hPipe, &p.ov, &cb, FALSE)) {
                reset_or_reconnect(p);
                continue;
            }
            arm_read(p);
            continue;
        }

        if (!GetOverlappedResult(p.hPipe, &p.ov, &cb, FALSE)) {
            reset_or_reconnect(p);
            continue;
        }
        if (cb < sizeof(RC_Request)) {
            reset_or_reconnect(p);
            continue;
        }
        {
            RC_Response resp;
            dispatch_capture(p.req, resp);
            if (!write_response_bounded(p, resp)) {
                reset_or_reconnect(p);
                continue;
            }
        }

        /* Drain up to 4 buffered requests before yielding to other clients / stop event. */
        bool needArm = true;
        for (int burst = 0; burst < 4; burst++) {
            if (WaitForSingleObject(hStop, 0) == WAIT_OBJECT_0) {
                needArm = false;
                break;
            }
            memset(&p.ov, 0, sizeof(p.ov));
            p.ov.hEvent = p.hEvent;
            ResetEvent(p.hEvent);
            DWORD cbRead = 0;
            BOOL ok = ReadFile(p.hPipe, &p.req, sizeof(p.req), &cbRead, &p.ov);
            if (ok) {
                if (cbRead >= sizeof(RC_Request)) {
                    RC_Response resp;
                    dispatch_capture(p.req, resp);
                    if (!write_response_bounded(p, resp)) {
                        reset_or_reconnect(p);
                        needArm = false;
                        break;
                    }
                    continue;
                }
                reset_or_reconnect(p);
                needArm = false;
                break;
            }
            DWORD err = GetLastError();
            if (err == ERROR_IO_PENDING) {
                p.state = PS_READING;
                needArm = false;
                break;
            }
            reset_or_reconnect(p);
            needArm = false;
            break;
        }
        if (needArm && WaitForSingleObject(hStop, 0) != WAIT_OBJECT_0) {
            arm_read(p);
        }
    }

    drop_all_wgc();
    drop_all_d3d();
    for (int i = 0; i < RC_MAX_SLOTS; i++) {
        if (g_slots[i].view) UnmapViewOfFile(g_slots[i].view);
        if (g_slots[i].hMap) CloseHandle(g_slots[i].hMap);
    }
    for (int i = 0; i < RC_MAX_PIPES; i++) {
        CancelIo(g_pipes[i].hPipe);
        CloseHandle(g_pipes[i].hPipe);
        CloseHandle(g_pipes[i].hEvent);
        CloseHandle(g_pipes[i].hWriteEvent);
    }
    CloseHandle(hStop);
    if (hSingle) CloseHandle(hSingle);
    return 0;
}
