/* VisionCore.c - High-speed AVX2 native vision core for PTCGPB.
   Exact mathematical parity with Gdip_ImageSearch (SearchDirection=1, Trans="")
   and MaskMatch.c (MM_Search), operating directly on raw 32bpp BGRA memory. */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <immintrin.h>

#ifdef _MSC_VER
#include <intrin.h>
#define VC_EXPORT __declspec(dllexport)
#define VC_TLS __declspec(thread)
#define VC_AVX2_FN __declspec(noinline)
#else
#include <cpuid.h>
#define VC_EXPORT __declspec(dllexport)
#define VC_TLS __thread
#define VC_AVX2_FN __attribute__((noinline, target("avx2")))
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#define MAX_NEEDLES 1024

typedef struct {
    int32_t x;
    int32_t y;
    uint8_t b;
    uint8_t g;
    uint8_t r;
    uint8_t _pad;
} OpaquePx;

typedef struct {
    int valid;
    int w;
    int h;
    int opaqueCount;
    int ax;
    int ay;
    uint32_t anchorBgra;
    int ax2;
    int ay2;
    uint32_t anchor2Bgra;
    OpaquePx* opaque;
} NeedleSlot;

typedef struct {
    int32_t slot;
    int32_t x1;
    int32_t y1;
    int32_t x2;
    int32_t y2;
    int32_t variation;
} VC_BatchReq;

typedef struct {
    int32_t count;
    int32_t x;
    int32_t y;
} VC_BatchRes;

static NeedleSlot g_needles[MAX_NEEDLES];

static int cpu_supports_avx2(void) {
#ifdef _MSC_VER
    int info[4] = {0};
    __cpuid(info, 0);
    if (info[0] < 7) return 0;
    __cpuidex(info, 1, 0);
    if ((info[2] & ((1 << 27) | (1 << 28))) != ((1 << 27) | (1 << 28))) return 0;
    if ((_xgetbv(0) & 6) != 6) return 0;
    __cpuidex(info, 7, 0);
    return (info[1] & (1 << 5)) != 0;
#else
    return __builtin_cpu_supports("avx2") ? 1 : 0;
#endif
}

VC_EXPORT int VC_HasAVX2(void) {
    static int cached = -1;
    if (cached < 0)
        cached = cpu_supports_avx2();
    return cached;
}

VC_EXPORT int VC_LoadNeedle(int slot, const uint8_t* bgra, int w, int h, int stride) {
    if (slot < 0 || slot >= MAX_NEEDLES || !bgra || w <= 0 || h <= 0 ||
        w > 16384 || h > 16384 || (size_t)stride < (size_t)w * 4u)
        return 0;

    NeedleSlot* ns = &g_needles[slot];
    if (ns->opaque) {
        free(ns->opaque);
        ns->opaque = NULL;
    }
    memset(ns, 0, sizeof(*ns));

    int cap = w * h;
    OpaquePx* px = (OpaquePx*)malloc((size_t)cap * sizeof(OpaquePx));
    if (!px)
        return 0;

    int cnt = 0;
    int64_t sumR = 0, sumG = 0, sumB = 0;
    for (int y = 0; y < h; y++) {
        const uint8_t* row = bgra + (size_t)y * stride;
        for (int x = 0; x < w; x++) {
            uint32_t v = *(const uint32_t*)(row + (size_t)x * 4);
            uint8_t a = (uint8_t)(v >> 24);
            if (a == 0)
                continue;
            uint8_t b = (uint8_t)(v & 0xFF);
            uint8_t g = (uint8_t)((v >> 8) & 0xFF);
            uint8_t r = (uint8_t)((v >> 16) & 0xFF);
            px[cnt].x = x;
            px[cnt].y = y;
            px[cnt].b = b;
            px[cnt].g = g;
            px[cnt].r = r;
            px[cnt]._pad = 0;
            sumR += r; sumG += g; sumB += b;
            cnt++;
        }
    }

    ns->valid = 1;
    ns->w = w;
    ns->h = h;
    ns->opaqueCount = cnt;
    ns->opaque = px;

    if (cnt > 0) {
        int meanR = (int)(sumR / cnt);
        int meanG = (int)(sumG / cnt);
        int meanB = (int)(sumB / cnt);

        /* Anchor 1: opaque pixel furthest from needle mean color */
        int bestIdx = 0, bestScore = -1;
        for (int i = 0; i < cnt; i++) {
            int dr = px[i].r - meanR;
            int dg = px[i].g - meanG;
            int db = px[i].b - meanB;
            int sc = (dr < 0 ? -dr : dr) + (dg < 0 ? -dg : dg) + (db < 0 ? -db : db);
            if (sc > bestScore) {
                bestScore = sc;
                bestIdx = i;
            }
        }
        ns->ax = px[bestIdx].x;
        ns->ay = px[bestIdx].y;
        ns->anchorBgra = (uint32_t)px[bestIdx].b | ((uint32_t)px[bestIdx].g << 8) | ((uint32_t)px[bestIdx].r << 16);

        /* Anchor 2: opaque pixel furthest from Anchor 1 */
        int best2Idx = 0, best2Score = -1;
        for (int i = 0; i < cnt; i++) {
            int dr = px[i].r - px[bestIdx].r;
            int dg = px[i].g - px[bestIdx].g;
            int db = px[i].b - px[bestIdx].b;
            int sc = (dr < 0 ? -dr : dr) + (dg < 0 ? -dg : dg) + (db < 0 ? -db : db);
            if (sc > best2Score) {
                best2Score = sc;
                best2Idx = i;
            }
        }
        ns->ax2 = px[best2Idx].x;
        ns->ay2 = px[best2Idx].y;
        ns->anchor2Bgra = (uint32_t)px[best2Idx].b | ((uint32_t)px[best2Idx].g << 8) | ((uint32_t)px[best2Idx].r << 16);
    }
    return 1;
}

static inline int px_match_bgr(uint32_t hayPx, uint32_t targetBgr, int var) {
    int hb = (int)(hayPx & 0xFF);
    int hg = (int)((hayPx >> 8) & 0xFF);
    int hr = (int)((hayPx >> 16) & 0xFF);
    int tb = (int)(targetBgr & 0xFF);
    int tg = (int)((targetBgr >> 8) & 0xFF);
    int tr = (int)((targetBgr >> 16) & 0xFF);
    int db = hb - tb; if (db < 0) db = -db; if (db > var) return 0;
    int dg = hg - tg; if (dg < 0) dg = -dg; if (dg > var) return 0;
    int dr = hr - tr; if (dr < 0) dr = -dr; if (dr > var) return 0;
    return 1;
}

static int verify_full_needle(const uint8_t* hay, int hStride, int x, int y, const NeedleSlot* ns, int var) {
    if (ns->opaqueCount == 0)
        return 1;
    const uint8_t* base = hay + (size_t)y * hStride + (size_t)x * 4;
    uint32_t p2 = *(const uint32_t*)(base + (size_t)ns->ay2 * hStride + (size_t)ns->ax2 * 4);
    if (!px_match_bgr(p2, ns->anchor2Bgra, var))
        return 0;

    const OpaquePx* op = ns->opaque;
    int cnt = ns->opaqueCount;
    for (int i = 0; i < cnt; i++) {
        uint32_t hp = *(const uint32_t*)(base + (size_t)op[i].y * hStride + (size_t)op[i].x * 4);
        int hb = (int)(hp & 0xFF);
        int hg = (int)((hp >> 8) & 0xFF);
        int hr = (int)((hp >> 16) & 0xFF);
        int db = hb - op[i].b; if (db < 0) db = -db; if (db > var) return 0;
        int dg = hg - op[i].g; if (dg < 0) dg = -dg; if (dg > var) return 0;
        int dr = hr - op[i].r; if (dr < 0) dr = -dr; if (dr > var) return 0;
    }
    return 1;
}

static VC_AVX2_FN int search_avx2(
    const uint8_t* hay, int hStride, const NeedleSlot* ns,
    int sx1, int sy1, int sx2, int sy2,
    int variation, int instances, int* outXY, int maxOut)
{
    int found = 0;
    if (ns->opaqueCount == 0) {
        for (int y = sy1; y < sy2; y++) {
            for (int x = sx1; x < sx2; x++) {
                if (outXY && found < maxOut) {
                    outXY[found * 2] = x;
                    outXY[found * 2 + 1] = y;
                }
                found++;
                if (instances > 0 && found >= instances)
                    return found;
            }
        }
        return found;
    }

    uint32_t anchor = ns->anchorBgra;
    __m256i vAnchor = _mm256_set1_epi32((int)anchor);
    uint8_t vbyte = (uint8_t)variation;
    uint32_t vpack = (uint32_t)vbyte | ((uint32_t)vbyte << 8) | ((uint32_t)vbyte << 16);
    __m256i vVar = _mm256_set1_epi32((int)vpack);
    __m256i vRgbMask = _mm256_set1_epi32(0x00FFFFFF);
    __m256i vZero = _mm256_setzero_si256();

    int ax = ns->ax;
    int ay = ns->ay;

    for (int y = sy1; y < sy2; y++) {
        const uint8_t* aRow = hay + (size_t)(y + ay) * hStride;
        int x = sx1;
        for (; x + 8 <= sx2; x += 8) {
            const uint8_t* p = aRow + (size_t)(x + ax) * 4;
            __m256i vHay = _mm256_loadu_si256((const __m256i*)p);
            __m256i diff = _mm256_or_si256(_mm256_subs_epu8(vHay, vAnchor), _mm256_subs_epu8(vAnchor, vHay));
            __m256i over = _mm256_and_si256(_mm256_subs_epu8(diff, vVar), vRgbMask);
            __m256i cmp = _mm256_cmpeq_epi32(over, vZero);
            uint32_t mask = (uint32_t)_mm256_movemask_ps(_mm256_castsi256_ps(cmp));
            while (mask) {
#ifdef _MSC_VER
                unsigned long bit;
                _BitScanForward(&bit, mask);
#else
                unsigned int bit = (unsigned int)__builtin_ctz(mask);
#endif
                mask &= (mask - 1);
                int cx = x + (int)bit;
                if (verify_full_needle(hay, hStride, cx, y, ns, variation)) {
                    if (outXY && found < maxOut) {
                        outXY[found * 2] = cx;
                        outXY[found * 2 + 1] = y;
                    }
                    found++;
                    if (instances > 0 && found >= instances) {
                        _mm256_zeroupper();
                        return found;
                    }
                }
            }
        }
        for (; x < sx2; x++) {
            uint32_t hp = *(const uint32_t*)(aRow + (size_t)(x + ax) * 4);
            if (px_match_bgr(hp, anchor, variation)) {
                if (verify_full_needle(hay, hStride, x, y, ns, variation)) {
                    if (outXY && found < maxOut) {
                        outXY[found * 2] = x;
                        outXY[found * 2 + 1] = y;
                    }
                    found++;
                    if (instances > 0 && found >= instances) {
                        _mm256_zeroupper();
                        return found;
                    }
                }
            }
        }
    }
    _mm256_zeroupper();
    return found;
}

static int search_scalar(
    const uint8_t* hay, int hStride, const NeedleSlot* ns,
    int sx1, int sy1, int sx2, int sy2,
    int variation, int instances, int* outXY, int maxOut)
{
    int found = 0;
    if (ns->opaqueCount == 0) {
        for (int y = sy1; y < sy2; y++) {
            for (int x = sx1; x < sx2; x++) {
                if (outXY && found < maxOut) {
                    outXY[found * 2] = x;
                    outXY[found * 2 + 1] = y;
                }
                found++;
                if (instances > 0 && found >= instances)
                    return found;
            }
        }
        return found;
    }

    uint32_t anchor = ns->anchorBgra;
    int ax = ns->ax, ay = ns->ay;
    for (int y = sy1; y < sy2; y++) {
        const uint8_t* aRow = hay + (size_t)(y + ay) * hStride;
        for (int x = sx1; x < sx2; x++) {
            uint32_t hp = *(const uint32_t*)(aRow + (size_t)(x + ax) * 4);
            if (px_match_bgr(hp, anchor, variation)) {
                if (verify_full_needle(hay, hStride, x, y, ns, variation)) {
                    if (outXY && found < maxOut) {
                        outXY[found * 2] = x;
                        outXY[found * 2 + 1] = y;
                    }
                    found++;
                    if (instances > 0 && found >= instances)
                        return found;
                }
            }
        }
    }
    return found;
}

VC_EXPORT int VC_Search(
    const uint8_t* hay, int hw, int hh, int hStride,
    int slot, int x1, int y1, int x2, int y2,
    int variation, int instances, int* outXY, int maxOut)
{
    if (!hay || hw <= 0 || hh <= 0 || hStride < hw * 4 || slot < 0 || slot >= MAX_NEEDLES)
        return -1001;
    if (variation < 0 || variation > 255)
        return -1002;
    if (x1 < 0 || y1 < 0)
        return -1003;

    const NeedleSlot* ns = &g_needles[slot];
    if (!ns->valid)
        return -1001;
    if (instances < 0)
        instances = 0;

    /* Exact Gdip_ImageSearch end bounds:
       OuterX2 := (!OuterX2 ? hWidth-nWidth+1 : OuterX2-nWidth+1) */
    int effX2 = (x2 <= 0) ? (hw - ns->w + 1) : (x2 - ns->w + 1);
    int effY2 = (y2 <= 0) ? (hh - ns->h + 1) : (y2 - ns->h + 1);
    if (effX2 > hw - ns->w + 1) effX2 = hw - ns->w + 1;
    if (effY2 > hh - ns->h + 1) effY2 = hh - ns->h + 1;
    if (x1 >= effX2 || y1 >= effY2)
        return 0;

    if (VC_HasAVX2())
        return search_avx2(hay, hStride, ns, x1, y1, effX2, effY2, variation, instances, outXY, maxOut);
    return search_scalar(hay, hStride, ns, x1, y1, effX2, effY2, variation, instances, outXY, maxOut);
}

VC_EXPORT int VC_SearchBatch(
    const uint8_t* hay, int hw, int hh, int hStride,
    const VC_BatchReq* reqs, int count, int stopOnFirst, VC_BatchRes* res)
{
    if (!hay || !reqs || !res || count <= 0)
        return 0;
    int firstHit = -1;
    for (int i = 0; i < count; i++) {
        int xy[2] = {-1, -1};
        int c = VC_Search(hay, hw, hh, hStride, reqs[i].slot,
                          reqs[i].x1, reqs[i].y1, reqs[i].x2, reqs[i].y2,
                          reqs[i].variation, 1, xy, 1);
        res[i].count = c;
        res[i].x = (c > 0) ? xy[0] : -1;
        res[i].y = (c > 0) ? xy[1] : -1;
        if (c > 0 && firstHit < 0) {
            firstHit = i;
            if (stopOnFirst)
                return firstHit + 1;
        }
    }
    return (firstHit >= 0) ? (firstHit + 1) : 0;
}

/* Optimized MaskMatch with TLS scratch buffers + precomputed linear offsets */
static VC_TLS uint8_t* tls_cls = NULL;
static VC_TLS size_t tls_cls_cap = 0;
static VC_TLS int* tls_integ = NULL;
static VC_TLS size_t tls_integ_cap = 0;
static VC_TLS int* tls_offs = NULL;
static VC_TLS size_t tls_offs_cap = 0;

VC_EXPORT int VC_MaskSearch(
    const uint8_t* scan, int stride,
    int rw, int rh,
    const uint16_t* navy, int navyN,
    const uint16_t* yellow, int yellowN,
    const uint16_t* other, int otherN,
    int mw, int mh,
    int minHits,
    int* outX, int* outY, int* outHits)
{
    if (navyN < 0 || yellowN < 0 || otherN < 0)
        return 0;
    if ((navyN > 0 && !navy) || (yellowN > 0 && !yellow) || (otherN > 0 && !other))
        return 0;
    int total = navyN + yellowN + otherN;
    if (!scan || rw < mw || rh < mh || total <= 0 || mw <= 0 || mh <= 0 ||
        rw > 16384 || rh > 16384 || (size_t)stride < (size_t)rw * 4u)
        return 0;

    size_t needCls = (size_t)rw * (size_t)rh;
    int iw = rw + 1;
    size_t needInteg = (size_t)iw * (size_t)(rh + 1);
    if (needCls > tls_cls_cap) {
        uint8_t* p = (uint8_t*)realloc(tls_cls, needCls);
        if (!p) return 0;
        tls_cls = p;
        tls_cls_cap = needCls;
    }
    if (needInteg > tls_integ_cap) {
        int* p = (int*)realloc(tls_integ, needInteg * sizeof(int));
        if (!p) return 0;
        tls_integ = p;
        tls_integ_cap = needInteg;
    }
    if ((size_t)total > tls_offs_cap) {
        int* p = (int*)realloc(tls_offs, (size_t)total * sizeof(int));
        if (!p) return 0;
        tls_offs = p;
        tls_offs_cap = (size_t)total;
    }

    uint8_t* cls = tls_cls;
    int* integ = tls_integ;
    memset(integ, 0, (size_t)iw * sizeof(int));

    for (int yy = 0; yy < rh; yy++) {
        const uint8_t* row = scan + (size_t)yy * stride;
        int* iPrev = integ + (size_t)yy * iw;
        int* iCur = iPrev + iw;
        uint8_t* cRow = cls + (size_t)yy * rw;
        iCur[0] = 0;
        int sum = 0;
        for (int xx = 0; xx < rw; xx++) {
            uint32_t argb = *(const uint32_t*)(row + (size_t)xx * 4);
            int b = (int)(argb & 255);
            int g = (int)((argb >> 8) & 255);
            int r = (int)((argb >> 16) & 255);
            int cl = 0;
            if (r < 160 && (b - r) > 12 && (g - r) > 4) {
                cl = 1;
                sum++;
            } else if (r > 200 && g > 170 && b < 150) {
                cl = 2;
            }
            cRow[xx] = (uint8_t)cl;
            iCur[xx + 1] = iPrev[xx + 1] + sum;
        }
    }

    int* navyOff = tls_offs;
    int* yellowOff = navyOff + navyN;
    int* otherOff = yellowOff + yellowN;
    for (int i = 0; i < navyN; i++)   navyOff[i]   = (navy[i] >> 8) * rw + (navy[i] & 255);
    for (int i = 0; i < yellowN; i++) yellowOff[i] = (yellow[i] >> 8) * rw + (yellow[i] & 255);
    for (int i = 0; i < otherN; i++)  otherOff[i]  = (other[i] >> 8) * rw + (other[i] & 255);

    int bestHits = minHits > 0 ? minHits - 1 : 0;
    int bestX = -1, bestY = -1;
    int found = 0;
    int baseCap = total / 4;
    if (minHits > 0 && total - minHits < baseCap)
        baseCap = total - minHits;

    for (int oy = 0; oy <= rh - mh && !found; oy++) {
        const int* iTop = integ + (size_t)oy * iw;
        const int* iBot = integ + (size_t)(oy + mh) * iw;
        for (int ox = 0; ox <= rw - mw; ox++) {
            int budget = total - bestHits;
            if (baseCap < budget)
                budget = baseCap;
            if (minHits > 0) {
                int nRect = iBot[ox + mw] - iTop[ox + mw] - iBot[ox] + iTop[ox];
                int needNavy = navyN - budget - mh;
                if (needNavy > 0 && nRect < needNavy)
                    continue;
            }

            int hits = 0, misses = 0, stop = 0;
            int pos = oy * rw + ox;
            int clsLen = rw * rh;
            for (int i = 0; i < navyN; i++) {
                int idx = pos + navyOff[i];
                int cl = (idx >= 1 && idx <= clsLen) ? cls[idx - 1] : 0;
                if (cl == 1)
                    hits++;
                else if (++misses > budget) {
                    stop = 1;
                    break;
                }
            }
            if (!stop) {
                for (int i = 0; i < yellowN; i++) {
                    int idx = pos + yellowOff[i];
                    int cl = (idx >= 1 && idx <= clsLen) ? cls[idx - 1] : 0;
                    if (cl == 2)
                        hits++;
                    else if (++misses > budget) {
                        stop = 1;
                        break;
                    }
                }
            }
            if (!stop) {
                for (int i = 0; i < otherN; i++) {
                    int idx = pos + otherOff[i];
                    int cl = (idx >= 1 && idx <= clsLen) ? cls[idx - 1] : 0;
                    if (cl == 0)
                        hits++;
                    else if (++misses > budget) {
                        stop = 1;
                        break;
                    }
                }
            }
            if (hits > bestHits) {
                bestHits = hits;
                bestX = ox;
                bestY = oy;
                if ((minHits > 0 && hits >= minHits) || hits == total) {
                    found = 1;
                    break;
                }
            }
        }
    }
    if (!found && bestX >= 0 && (minHits <= 0 || bestHits >= minHits))
        found = 1;
    if (found) {
        if (outX) *outX = bestX;
        if (outY) *outY = bestY;
        if (outHits) *outHits = bestHits;
    }
    return found;
}

static void vc_free_tls(void) {
    if (tls_cls) { free(tls_cls); tls_cls = NULL; tls_cls_cap = 0; }
    if (tls_integ) { free(tls_integ); tls_integ = NULL; tls_integ_cap = 0; }
    if (tls_offs) { free(tls_offs); tls_offs = NULL; tls_offs_cap = 0; }
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) {
    (void)hinst;
    if (reason == DLL_THREAD_DETACH || (reason == DLL_PROCESS_DETACH && reserved == NULL)) {
        vc_free_tls();
    }
    return TRUE;
}
