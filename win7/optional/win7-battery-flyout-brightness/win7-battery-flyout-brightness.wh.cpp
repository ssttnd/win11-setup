// ==WindhawkMod==
// @id              win7-battery-flyout-brightness
// @name            Win7 Battery Flyout Brightness
// @description     Adds a Windows 7 style "Screen brightness" slider and an "Enable adaptive brightness" checkbox to the legacy battery flyout
// @version         1.2.3
// @author          ssttnd
// @github          https://github.com/ssttnd
// @include         explorer.exe
// @architecture    x86-64
// @compilerOptions -lcomctl32 -lgdi32 -luxtheme -lgdiplus -lole32 -loleaut32 -lwbemuuid -lpowrprof -lpropsys
// ==/WindhawkMod==

// ==WindhawkModSettings==
/*
- hideBrightnessWarning: true
  $name: Hide the brightness warning
  $description: Hides "Your current brightness setting might reduce battery life." (the slider is right below)
- hideAdjustBrightnessLink: true
  $name: Hide the "Adjust screen brightness" link
  $description: The link only opens Power Options, which the slider replaces
- showDivider: true
  $name: Divider above the brightness block
*/
// ==/WindhawkModSettings==

// ==WindhawkModReadme==
/*
# Win7 Battery Flyout Brightness

Adds a brightness block to the legacy (Windows 7 / 8.1 style) battery flyout that
`stobject.dll` shows when you click the battery icon in the notification area:

* **Screen brightness:** - a horizontal Windows 7 style slider (dim sun / bright sun,
  the same wording as the Windows 7 Power Options window). It changes the brightness
  of the built-in display through WMI (`WmiMonitorBrightnessMethods.WmiSetBrightness`)
  and shows the current value every time the flyout opens.
* **Enable adaptive brightness** - the Windows 7 power setting name. Toggles adaptive
  brightness of the active power plan for both "On battery" and "Plugged in".

How it works: the flyout is a DirectUI window built from the `UIFILE` resource 500 of
`stobject.dll`. The mod inserts an empty block (`atom(w7brightness)`) right above the
"Adjust screen brightness / More power options" link area and draws the controls on
top of it in a child window (double buffered, DPI aware, theme parts `TRACKBAR`,
`BUTTON` and `Flyout`).

While adaptive brightness is on the slider is greyed out. By default the stock
"Your current brightness setting might reduce battery life." warning and the
"Adjust screen brightness" link are hidden (see the settings).

If the flyout was already open once before the mod was first enabled, **restart
Explorer** once. After disabling the mod an empty block stays until Explorer restarts.

Requires the legacy battery flyout (`stobject.dll` + `BatMeter.dll`), e.g. a Windows 7
`explorer.exe` setup.
*/
// ==/WindhawkModReadme==

#include <windhawk_utils.h>

#include <windows.h>
#include <windowsx.h>
#include <commctrl.h>
#include <uxtheme.h>
#include <vssym32.h>
#include <powrprof.h>
#include <tlhelp32.h>
#include <sensorsapi.h>
#include <propvarutil.h>
#include <wbemidl.h>
#include <gdiplus.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <string>

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------

#ifdef W7B_FILE_LOG
#include <cstdio>
#undef Wh_Log
#define Wh_Log(fmt, ...) FileLog(fmt, ##__VA_ARGS__)
static void FileLog(const WCHAR* fmt, ...) {
    WCHAR buf[1024];
    va_list ap;
    va_start(ap, fmt);
    _vsnwprintf_s(buf, _TRUNCATE, fmt, ap);
    va_end(ap);
    WCHAR path[MAX_PATH];
    ExpandEnvironmentStringsW(L"%TEMP%\\w7bright.log", path, MAX_PATH);
    FILE* f = _wfopen(path, L"a");
    if (f) { fwprintf(f, L"[%lu] %s\n", GetCurrentThreadId(), buf); fclose(f); }
}
#endif

static struct {
    bool hideBrightnessWarning;
    bool hideAdjustBrightnessLink;
    bool showDivider;
} g_settings;

static void LoadSettings() {
    g_settings.hideBrightnessWarning = Wh_GetIntSetting(L"hideBrightnessWarning") != 0;
    g_settings.hideAdjustBrightnessLink = Wh_GetIntSetting(L"hideAdjustBrightnessLink") != 0;
    g_settings.showDivider = Wh_GetIntSetting(L"showDivider") != 0;
}

static HINSTANCE g_hInst;
static ULONG_PTR g_gdiplusToken;

static const WCHAR kSpacerId[] = L"w7brightness";
static const WCHAR kPanelClass[] = L"Win7BatteryFlyoutBrightnessPanel";
static const WCHAR kHeaderClass[] = L"Win7BatteryFlyoutHeader";
static const WCHAR kRootProp[] = L"Win7BatteryFlyoutBrightness.Root";
static void* EnsureSpacer(void* root);

// UI strings (Windows 7 wording).
static const WCHAR kLabelBrightness[] = L"Screen brightness:";
static const WCHAR kLabelAdaptive[] = L"Enable adaptive brightness";

static const GUID kGuidVideoSubgroup = {
    0x7516b95f, 0xf776, 0x4464, {0x8c, 0x53, 0x06, 0x16, 0x7f, 0x40, 0xcc, 0x99}};
static const GUID kGuidVideoBrightness = {
    0xaded5e82, 0xb909, 0x4619, {0x99, 0x49, 0xf5, 0xd7, 0x1d, 0xac, 0x0b, 0xcb}};
static const GUID kGuidAdaptiveBrightness = {
    0xfbd9aa66, 0x9553, 0x4097, {0xba, 0x44, 0xed, 0x6e, 0x9d, 0x65, 0xea, 0xb8}};

static HWND g_hFlyout;     // BatMeterFlyout
static HWND g_hDui;        // DirectUIHWND inside the flyout
static HWND g_hPanel;      // our child window
static void* g_spacer;     // DirectUI::Element* of the inserted block
static void* g_stobjParser;  // DUIXmlParser used for stobject's UIFILE

enum {
    WM_APP_BRIGHTNESS = WM_APP + 0x31,  // wParam: 1 = ok, lParam: value
    WM_APP_DESTROYPANEL,
    WM_APP_REPOSITION,
};

// ---------------------------------------------------------------------------
// DirectUI (dui70.dll) exports
// ---------------------------------------------------------------------------

using DuiStrToID_t = ATOM(WINAPI*)(LPCWSTR);
using DuiFindDescendent_t = void*(WINAPI*)(void* pElement, ATOM id);
using DuiGetParent_t = void*(WINAPI*)(void* pElement);
using DuiGetLocation_t = const POINT*(WINAPI*)(void* pElement, void** ppValue);
using DuiGetExtent_t = const SIZE*(WINAPI*)(void* pElement, void** ppValue);
using DuiGetVisible_t = bool(WINAPI*)(void* pElement);
using DuiValueRelease_t = void(WINAPI*)(void* pValue);
using DuiSetXML_t = HRESULT(WINAPI*)(void* pThis, LPCWSTR xml, HINSTANCE hRes, HINSTANCE hCtl);
using DuiSetXMLFromResource_t = HRESULT(WINAPI*)(void* pThis, UINT id, HINSTANCE hRes, HINSTANCE hCtl);
using DuiCreateElement_t = HRESULT(WINAPI*)(void* pThis, LPCWSTR resid, void* pSubstitute,
                                            void* pParent, DWORD* pdwDefer, void** ppElement);

static DuiStrToID_t pStrToID;
static DuiFindDescendent_t pFindDescendent;
static DuiGetParent_t pGetParent;
static DuiGetLocation_t pGetLocation;
static DuiGetExtent_t pGetExtent;
static DuiGetVisible_t pGetVisible;
static DuiValueRelease_t pValueRelease;
static DuiSetXML_t pSetXML;
static HRESULT(WINAPI* pElementCreate)(UINT nCreate, void* pParent, DWORD* pdwDefer, void** ppElement);
static HRESULT(WINAPI* pElementAdd)(void* pThis, void* pChild);
static HRESULT(WINAPI* pSetLayoutPos)(void* pThis, int pos);
static HRESULT(WINAPI* pSetHeight)(void* pThis, int height);
static HRESULT(WINAPI* pSetID)(void* pThis, LPCWSTR id);
static HRESULT(WINAPI* pSetWidth)(void* pThis, int width);
static ATOM(WINAPI* pGetID)(void* pThis);
static HRESULT(WINAPI* pSetVisible_orig)(void* pThis, bool visible);

// Elements of the stock flyout that the mod keeps hidden.
static bool IsHiddenElementId(ATOM id) {
    if (!id || !pStrToID) return false;
    if (g_settings.hideBrightnessWarning && id == pStrToID(L"warningmsg")) return true;
    if (g_settings.hideAdjustBrightnessLink && id == pStrToID(L"adjustscreenbrightness")) return true;
    return false;
}

static HRESULT WINAPI SetVisible_hook(void* pThis, bool visible) {
    if (visible && pGetID && IsHiddenElementId(pGetID(pThis))) visible = false;
    return pSetVisible_orig(pThis, visible);
}

static HRESULT(WINAPI* pSetContentString)(void* pThis, LPCWSTR s);

// While charging: "39%, 3h 15m remaining" (time until full) instead of stobject's text.
static bool GetChargingText(WCHAR* buf, size_t cch) {
    SYSTEM_POWER_STATUS sps = {};
    if (!GetSystemPowerStatus(&sps) || sps.BatteryFlag == 255) return false;
    if (!(sps.BatteryFlag & 8)) {
        // Discharging: Windows' own estimate of the time left.
        if (sps.ACLineStatus == 1 || sps.BatteryLifeTime == (DWORD)-1 || sps.BatteryLifePercent > 100) return false;
        DWORD m = (sps.BatteryLifeTime + 30) / 60;
        if (m == 0) return false;
        if (m >= 60)
            swprintf_s(buf, cch, L"%u%%, %uh %um remaining", sps.BatteryLifePercent, m / 60, m % 60);
        else
            swprintf_s(buf, cch, L"%u%%, %um remaining", sps.BatteryLifePercent, m);
        return true;
    }
    SYSTEM_BATTERY_STATE bs = {};
    if (CallNtPowerInformation(SystemBatteryState, nullptr, 0, &bs, sizeof(bs)) != 0) return false;
    long rate = (long)bs.Rate;   // mW, > 0 while charging
    if (!bs.Charging || rate <= 0 || bs.MaxCapacity <= bs.RemainingCapacity) return false;
    DWORD minutes = (DWORD)((double)(bs.MaxCapacity - bs.RemainingCapacity) * 60.0 / rate + 0.5);
    if (minutes == 0 || minutes > 24 * 60) return false;
    if (minutes >= 60)
        swprintf_s(buf, cch, L"%u%%, %uh %um remaining", sps.BatteryLifePercent, minutes / 60, minutes % 60);
    else
        swprintf_s(buf, cch, L"%u%%, %um remaining", sps.BatteryLifePercent, minutes);
    return true;
}

// Battery header ("Battery remaining" + "NN% remaining") drawn by the mod, Action
// Center style. stobject's text is captured here; its own element is kept out of layout.
static WCHAR g_statusText[160];
static HWND g_hHeader;
static void* g_headEl;   // DirectUI element reserving the header area

static LPCWSTR GetHeaderTitle() {
    SYSTEM_POWER_STATUS sps = {};
    GetSystemPowerStatus(&sps);
    if (sps.BatteryFlag != 255 && (sps.BatteryFlag & 8)) return L"Battery charging";
    if (sps.ACLineStatus == 1 && sps.BatteryLifePercent >= 100) return L"Battery fully charged";
    return L"Battery discharging";
}

static HRESULT(WINAPI* pSetContentString_orig)(void* pThis, LPCWSTR s);
static HRESULT WINAPI SetContentString_hook(void* pThis, LPCWSTR s) {
    if (pGetID && pStrToID && pGetID(pThis) == pStrToID(L"BatteryDescription")) {
        WCHAR buf[128];
        if (GetChargingText(buf, ARRAYSIZE(buf))) s = buf;
        if (s) wcsncpy_s(g_statusText, s, _TRUNCATE);
        if (g_hHeader) InvalidateRect(g_hHeader, nullptr, FALSE);
    }
    return pSetContentString_orig(pThis, s);
}

static void UpdateBatteryHeader(void* root) {
    if (!root || !pFindDescendent) return;
    void* h = pFindDescendent(root, pStrToID(L"w7batthead"));
    if (h) g_headEl = h;
    if (g_hHeader) InvalidateRect(g_hHeader, nullptr, FALSE);
}

static void HideStockElements(void* root) {
    if (!root || !pFindDescendent || !pSetVisible_orig) return;
    const WCHAR* ids[] = {L"warningmsg", L"adjustscreenbrightness"};
    for (const WCHAR* name : ids) {
        ATOM id = pStrToID(name);
        if (!IsHiddenElementId(id)) continue;
        void* e = (pGetID && pGetID(root) == id) ? root : pFindDescendent(root, id);
        if (!e) continue;
        // Invisible DirectUI elements still take part in layout; LP_None (-3) removes them.
        // Invisible elements still take space: LP_None (-3) drops them from border
        // layouts, a zero height from flow layouts (the link area).
        if (pSetLayoutPos) pSetLayoutPos(e, -3 /*LP_None*/);
        if (pSetHeight) pSetHeight(e, 0);
        pSetVisible_orig(e, false);
    }
}
static DuiSetXMLFromResource_t pSetXMLFromResource_orig;
static DuiCreateElement_t pCreateElement_orig;

// Element rectangle in DirectUIHWND client coordinates.
static bool GetElementRect(void* el, RECT* rc);
static bool GetSpacerRect(RECT* rc) { return GetElementRect(g_spacer, rc); }
static bool GetElementRect(void* el, RECT* rc) {
    if (!el || !pGetLocation || !pGetExtent || !pGetParent || !pValueRelease) {
        return false;
    }
    if (pGetVisible && !pGetVisible(el)) {
        return false;
    }
    void* v = nullptr;
    const SIZE* ext = pGetExtent(el, &v);
    SIZE size = ext ? *ext : SIZE{};
    if (v) pValueRelease(v);
    if (size.cx <= 0 || size.cy <= 0) {
        return false;
    }
    POINT pt = {};
    int depth = 0;
    for (void* e = el; e && depth < 64; e = pGetParent(e), depth++) {
        v = nullptr;
        const POINT* loc = pGetLocation(e, &v);
        if (loc) {
            pt.x += loc->x;
            pt.y += loc->y;
        }
        if (v) pValueRelease(v);
    }
    *rc = {pt.x, pt.y, pt.x + size.cx, pt.y + size.cy};
    return true;
}

// ---------------------------------------------------------------------------
// Metrics / theme helpers
// ---------------------------------------------------------------------------

static int Scale(int v, int dpi) { return MulDiv(v, dpi, 96); }

static HFONT CreateFlyoutFont(int dpi) {
    LOGFONTW lf = {};
    bool ok = false;
    HTHEME th = OpenThemeData(nullptr, L"Flyout");
    if (th) {
        HDC hdc = GetDC(nullptr);
        ok = SUCCEEDED(GetThemeFont(th, hdc, 2 /*FLYOUT_BODY*/, 0, TMT_FONT, &lf));
        ReleaseDC(nullptr, hdc);
        CloseThemeData(th);
    }
    if (!ok) {
        NONCLIENTMETRICSW ncm = {sizeof(ncm)};
        if (SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS, sizeof(ncm), &ncm, 0, dpi)) {
            lf = ncm.lfMessageFont;
        } else {
            lf.lfHeight = -Scale(12, dpi);
            wcscpy_s(lf.lfFaceName, L"Segoe UI");
        }
    }
    lf.lfQuality = CLEARTYPE_QUALITY;
    return CreateFontIndirectW(&lf);
}

static COLORREF GetFlyoutTextColor() {
    COLORREF cr = GetSysColor(COLOR_WINDOWTEXT);
    HTHEME th = OpenThemeData(nullptr, L"Flyout");
    if (th) {
        COLORREF c;
        if (SUCCEEDED(GetThemeColor(th, 2, 0, TMT_TEXTCOLOR, &c))) cr = c;
        CloseThemeData(th);
    }
    return cr;
}

struct PanelLayout {
    int dpi;
    int height;           // total height needed
    RECT divider;         // like atom(divider)
    RECT label;           // "Screen brightness:"
    RECT sunDim, sunBright;
    int trackL, trackR;   // channel extent
    int thumbW, thumbH;
    int thumbTop;
    int thumbMin, thumbMax;  // range of thumb centre
    int trackCy;
    int tickTop, tickLen;
    RECT checkbox;        // glyph
    RECT checkText;       // text
    RECT checkHit;        // clickable area
};

static SIZE GetThemeSizeScaled(LPCWSTR cls, int part, int state, SIZE fallback, int dpi) {
    SIZE sz = {};
    HTHEME th = OpenThemeData(nullptr, cls);
    if (th) {
        HDC hdc = GetDC(nullptr);
        if (FAILED(GetThemePartSize(th, hdc, part, state, nullptr, TS_DRAW, &sz))) sz = {};
        ReleaseDC(nullptr, hdc);
        CloseThemeData(th);
    }
    if (sz.cx <= 0 || sz.cy <= 0) {
        sz = {Scale(fallback.cx, dpi), Scale(fallback.cy, dpi)};
    } else if (dpi > 120 && sz.cy < Scale(fallback.cy, dpi) * 2 / 3) {
        // Theme returned 96-DPI metrics; scale them.
        sz = {Scale(sz.cx, dpi), Scale(sz.cy, dpi)};
    }
    return sz;
}

static PanelLayout ComputeLayout(HFONT font, int dpi, int width) {
    PanelLayout l = {};
    l.dpi = dpi;
    const int padX = Scale(16, dpi);

    HDC hdc = GetDC(nullptr);
    HGDIOBJ old = SelectObject(hdc, font);
    TEXTMETRICW tm;
    GetTextMetricsW(hdc, &tm);
    SelectObject(hdc, old);
    ReleaseDC(nullptr, hdc);
    const int textH = tm.tmHeight;

    // Divider exactly like the flyout's own atom(divider): 4rp above, 1rp line, 2rp below.
    int y = Scale(4, dpi);
    l.divider = {0, y, width, y + std::max(1, Scale(1, dpi))};
    y = l.divider.bottom + Scale(2, dpi);

    // Section label, styled like atom(selectplan) "Select a power plan:" (16rp / 3rp padding).
    y += Scale(3, dpi);
    l.label = {padX, y, width - padX, y + textH};
    y += textH + Scale(3, dpi) + Scale(4, dpi);

    SIZE thumb = GetThemeSizeScaled(VSCLASS_TRACKBAR, TKP_THUMBBOTTOM, TUBS_NORMAL, {11, 19}, dpi);
    l.thumbW = thumb.cx;
    l.thumbH = thumb.cy;
    l.thumbTop = y;
    l.trackCy = y + l.thumbW / 2 + Scale(1, dpi);
    l.tickLen = Scale(3, dpi);
    l.tickTop = y + l.thumbH + Scale(1, dpi);

    // Slider row is indented under the label like the plan radio buttons (16rp + 5rp).
    // Everything lines up with the left edge of the label text.
    const int rowX = padX;
    const int sunBox = Scale(16, dpi);
    const int sunGap = Scale(4, dpi);
    l.sunDim = {rowX, l.trackCy - sunBox / 2, rowX + sunBox, l.trackCy - sunBox / 2 + sunBox};
    l.sunBright = {width - rowX - sunBox, l.sunDim.top, width - rowX, l.sunDim.bottom};
    l.trackL = l.sunDim.right + sunGap;
    l.trackR = l.sunBright.left - sunGap;
    l.thumbMin = l.trackL + l.thumbW / 2;
    l.thumbMax = l.trackR - l.thumbW / 2;
    if (l.thumbMax <= l.thumbMin) l.thumbMax = l.thumbMin + 1;

    y = l.tickTop + l.tickLen + Scale(8, dpi);

    SIZE cb = GetThemeSizeScaled(VSCLASS_BUTTON, BP_CHECKBOX, CBS_UNCHECKEDNORMAL, {13, 13}, dpi);
    int rowH = std::max((int)cb.cy, textH);
    int cbTop = y + (rowH - cb.cy) / 2;
    l.checkbox = {rowX, cbTop, rowX + cb.cx, cbTop + cb.cy};
    l.checkText = {l.checkbox.right + Scale(4, dpi), y + (rowH - textH) / 2, width - padX,
                   y + (rowH - textH) / 2 + textH};
    l.checkHit = {rowX - Scale(2, dpi), y - Scale(2, dpi), width - padX, y + rowH + Scale(2, dpi)};
    y += rowH + Scale(10, dpi);

    l.height = y;
    return l;
}

// ---------------------------------------------------------------------------
// Brightness (WMI) worker
// ---------------------------------------------------------------------------

static HANDLE g_hWorker;
static HANDLE g_hWorkerEvent;
static std::atomic<bool> g_workerStop{false};
static std::atomic<int> g_setRequest{-1};
static std::atomic<bool> g_readRequest{false};
static std::atomic<int> g_cachedBrightness{-1};
static std::atomic<bool> g_brightnessSupported{true};
static std::atomic<int> g_pendingSets{0};

struct WmiState {
    IWbemServices* svc = nullptr;
    BSTR methodsPath = nullptr;
    IWbemClassObject* inParamsDef = nullptr;

    bool Connect() {
        if (svc) return true;
        IWbemLocator* loc = nullptr;
        if (FAILED(CoCreateInstance(CLSID_WbemLocator, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_IWbemLocator, (void**)&loc))) {
            return false;
        }
        BSTR ns = SysAllocString(L"ROOT\\WMI");
        HRESULT hr = loc->ConnectServer(ns, nullptr, nullptr, nullptr, 0, nullptr, nullptr, &svc);
        SysFreeString(ns);
        loc->Release();
        if (FAILED(hr)) {
            svc = nullptr;
            return false;
        }
        CoSetProxyBlanket(svc, RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE, nullptr,
                          RPC_C_AUTHN_LEVEL_CALL, RPC_C_IMP_LEVEL_IMPERSONATE, nullptr,
                          EOAC_NONE);
        return true;
    }

    IWbemClassObject* QueryFirst(LPCWSTR query) {
        IEnumWbemClassObject* en = nullptr;
        BSTR lang = SysAllocString(L"WQL");
        BSTR q = SysAllocString(query);
        HRESULT hr = svc->ExecQuery(lang, q, WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY,
                                    nullptr, &en);
        SysFreeString(lang);
        SysFreeString(q);
        if (FAILED(hr) || !en) return nullptr;
        CoSetProxyBlanket(en, RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE, nullptr,
                          RPC_C_AUTHN_LEVEL_CALL, RPC_C_IMP_LEVEL_IMPERSONATE, nullptr,
                          EOAC_NONE);
        IWbemClassObject* obj = nullptr;
        ULONG ret = 0;
        if (FAILED(en->Next(5000, 1, &obj, &ret)) || ret == 0) obj = nullptr;
        en->Release();
        return obj;
    }

    int Read() {
        if (!Connect()) return -1;
        IWbemClassObject* obj =
            QueryFirst(L"SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE");
        if (!obj) return -1;
        VARIANT v;
        VariantInit(&v);
        int result = -1;
        if (SUCCEEDED(obj->Get(L"CurrentBrightness", 0, &v, nullptr, nullptr))) {
            if (v.vt == VT_UI1) result = v.bVal;
            else if (v.vt == VT_I4) result = v.lVal;
            else if (v.vt == VT_I2) result = v.iVal;
        }
        VariantClear(&v);
        obj->Release();
        return result;
    }

    bool Set(int value) {
        if (!Connect()) return false;
        if (!methodsPath) {
            IWbemClassObject* obj = QueryFirst(
                L"SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE");
            if (!obj) return false;
            VARIANT v;
            VariantInit(&v);
            if (SUCCEEDED(obj->Get(L"__PATH", 0, &v, nullptr, nullptr)) && v.vt == VT_BSTR) {
                methodsPath = SysAllocString(v.bstrVal);
            }
            VariantClear(&v);
            obj->Release();
            if (!methodsPath) return false;
        }
        if (!inParamsDef) {
            IWbemClassObject* cls = nullptr;
            BSTR clsName = SysAllocString(L"WmiMonitorBrightnessMethods");
            HRESULT hr = svc->GetObject(clsName, 0, nullptr, &cls, nullptr);
            SysFreeString(clsName);
            if (FAILED(hr) || !cls) return false;
            cls->GetMethod(L"WmiSetBrightness", 0, &inParamsDef, nullptr);
            cls->Release();
            if (!inParamsDef) return false;
        }
        IWbemClassObject* in = nullptr;
        if (FAILED(inParamsDef->SpawnInstance(0, &in)) || !in) return false;
        VARIANT vt;
        VariantInit(&vt);
        vt.vt = VT_I4;
        vt.lVal = 0;
        in->Put(L"Timeout", 0, &vt, 0);
        VARIANT vb;
        VariantInit(&vb);
        vb.vt = VT_UI1;
        vb.bVal = (BYTE)value;
        in->Put(L"Brightness", 0, &vb, 0);
        BSTR method = SysAllocString(L"WmiSetBrightness");
        HRESULT hr = svc->ExecMethod(methodsPath, method, 0, nullptr, in, nullptr, nullptr);
        SysFreeString(method);
        in->Release();
        return SUCCEEDED(hr);
    }

    void Release() {
        if (inParamsDef) inParamsDef->Release();
        if (methodsPath) SysFreeString(methodsPath);
        if (svc) svc->Release();
        inParamsDef = nullptr;
        methodsPath = nullptr;
        svc = nullptr;
    }
};

static void PostBrightness(bool ok, int value) {
    HWND panel = g_hPanel;
    if (panel) PostMessageW(panel, WM_APP_BRIGHTNESS, ok ? 1 : 0, value);
}

// ---------------------------------------------------------------------------
// Own adaptive brightness. On this kind of setup Windows' ALS-driven brightness
// (SensrSvc) doesn't react to the sensor, so when "Enable adaptive brightness" is on
// the mod follows the ambient light sensor itself (Sensor API, Windows 7 era).
// ---------------------------------------------------------------------------

static int ReadAdaptiveBrightness();

static const CLSID kClsidSensorManager = {
    0x77a1c827, 0xfcd2, 0x4689, {0x89, 0x15, 0x9d, 0x61, 0x3c, 0xc5, 0xfa, 0x3e}};
static const GUID kSensorTypeAmbientLight = {
    0x97f115c8, 0x599a, 0x4153, {0x88, 0x94, 0xd2, 0xd1, 0x28, 0x99, 0x91, 0x8a}};
static const PROPERTYKEY kSensorLux = {
    {0xe4c77ce2, 0xdcb7, 0x46e9, {0x84, 0x39, 0x4f, 0xec, 0x54, 0x88, 0x33, 0xa6}}, 2};

struct AlsState {
    ISensorManager* mgr = nullptr;
    ISensor* sensor = nullptr;
    double smoothLux = -1;
    double hist[5] = {};
    int count = 0;
    DWORD lastTry = 0;

    bool Open() {
        if (sensor) return true;
        if (GetTickCount() - lastTry < 30000 && lastTry) return false;
        lastTry = GetTickCount();
        if (!mgr && FAILED(CoCreateInstance(kClsidSensorManager, nullptr, CLSCTX_INPROC_SERVER,
                                            __uuidof(ISensorManager), (void**)&mgr))) {
            mgr = nullptr;
            return false;
        }
        ISensorCollection* coll = nullptr;
        if (FAILED(mgr->GetSensorsByType(kSensorTypeAmbientLight, &coll)) || !coll) return false;
        ULONG n = 0;
        coll->GetCount(&n);
        if (n) coll->GetAt(0, &sensor);
        coll->Release();
        return sensor != nullptr;
    }

    // Returns lux or -1.
    double Read() {
        if (!Open()) return -1;
        ISensorDataReport* rep = nullptr;
        if (FAILED(sensor->GetData(&rep)) || !rep) {
            sensor->Release();
            sensor = nullptr;
            return -1;
        }
        PROPVARIANT pv;
        PropVariantInit(&pv);
        double lux = -1;
        if (SUCCEEDED(rep->GetSensorValue(kSensorLux, &pv))) {
            if (pv.vt == VT_R4) lux = pv.fltVal;
            else if (pv.vt == VT_R8) lux = pv.dblVal;
            else if (pv.vt == VT_UI4) lux = pv.ulVal;
        }
        PropVariantClear(&pv);
        rep->Release();
        return lux;
    }

    void Release() {
        if (sensor) sensor->Release();
        if (mgr) mgr->Release();
        sensor = nullptr;
        mgr = nullptr;
    }
};

// Brightness for an ambient light level. The sensor sits behind the bezel glass and
// reads low (~35 lux in a lit room), so the curve is shifted up accordingly.
static int BrightnessForLux(double lux) {
    // ~3 lux -> 58 %, 15 -> 76 %, 35 -> 87 %, 100+ -> 100 %
    double b = 40.0 + 30.0 * log10(lux + 1.0);
    return b < 10 ? 10 : b > 100 ? 100 : (int)(b + 0.5);
}

#ifndef DEVICE_NOTIFY_CALLBACK
#define DEVICE_NOTIFY_CALLBACK 2
typedef ULONG(CALLBACK* PDEVICE_NOTIFY_CALLBACK_ROUTINE_W7B)(PVOID, ULONG, PVOID);
typedef struct {
    PDEVICE_NOTIFY_CALLBACK_ROUTINE_W7B Callback;
    PVOID Context;
} DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS;
#endif

// Adaptive on/off, kept current by a power-setting notification (no polling).
static std::atomic<int> g_adaptiveOn{-1};
static HPOWERNOTIFY g_hPowerNotify;

static ULONG CALLBACK PowerSettingCallback(PVOID, ULONG type, PVOID) {
    if (type == PBT_POWERSETTINGCHANGE) {
        g_adaptiveOn = ReadAdaptiveBrightness() == 1 ? 1 : 0;
        if (g_hWorkerEvent) SetEvent(g_hWorkerEvent);
    }
    return 0;
}

static void AdaptiveTick(WmiState& wmi, AlsState& als) {
    // With an overlay power scheme active Windows doesn't always notify about the
    // base-scheme value, so while on, re-check it every few ticks (cheap, only when on).
    static int tick = 0;
    if (g_adaptiveOn == 1 && ++tick % 4 == 0) g_adaptiveOn = ReadAdaptiveBrightness() == 1 ? 1 : 0;
    if (g_adaptiveOn != 1) {
        als.smoothLux = -1;
        als.count = 0;
        return;
    }
    double lux = als.Read();
    if (lux < 0) return;
    // Median of the last 5 readings drops the sensor's single-sample spikes, then a slow
    // average; nothing is changed until 3 readings are in (no jump right after enabling).
    als.hist[als.count % 5] = lux;
    als.count++;
    int n = als.count < 5 ? als.count : 5;
    double sorted[5];
    for (int i = 0; i < n; i++) sorted[i] = als.hist[i];
    std::sort(sorted, sorted + n);
    double med = sorted[n / 2];
    als.smoothLux = als.smoothLux < 0 ? med : als.smoothLux * 0.75 + med * 0.25;
    if (als.count < 3) return;
    int target = BrightnessForLux(als.smoothLux);
    int cur = g_cachedBrightness;
    if (cur < 0) {
        cur = wmi.Read();
        if (cur < 0) return;
        g_cachedBrightness = cur;
    }
    int diff = target - cur;
    if (diff > -4 && diff < 4) return;  // hysteresis
    int step = diff > 0 ? std::min(diff, 4) : std::max(diff, -4);  // smooth ramp
    int next = cur + step;
    if (wmi.Set(next)) {
        g_cachedBrightness = next;
        PostBrightness(true, next);
    }
}

static DWORD WINAPI WorkerThread(LPVOID) {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    WmiState wmi;
    AlsState als;
    while (!g_workerStop) {
        // Sleeps until something happens; only while adaptive brightness is on does it
        // wake every 1.5 s to read the light sensor.
        DWORD w = WaitForSingleObject(g_hWorkerEvent, g_adaptiveOn == 1 ? 1500 : INFINITE);
        if (g_workerStop) break;
        if (w == WAIT_TIMEOUT) {
            AdaptiveTick(wmi, als);
            continue;
        }
        while (!g_workerStop) {
            int set = g_setRequest.exchange(-1);
            if (set >= 0) {
                bool ok = wmi.Set(set);
                Wh_Log(L"WmiSetBrightness(%d) -> %d", set, ok);
                if (ok) g_cachedBrightness = set;
                g_pendingSets--;
                if (!ok) {
                    int cur = wmi.Read();
                    g_brightnessSupported = cur >= 0;
                    if (cur >= 0) g_cachedBrightness = cur;
                    PostBrightness(cur >= 0, cur);
                }
                continue;
            }
            if (g_readRequest.exchange(false)) {
                int cur = wmi.Read();
                g_brightnessSupported = cur >= 0;
                if (cur >= 0) g_cachedBrightness = cur;
                PostBrightness(cur >= 0, cur);
                continue;
            }
            break;
        }
    }
    als.Release();
    wmi.Release();
    CoUninitialize();
    return 0;
}

static void RequestRead() {
    g_readRequest = true;
    if (g_hWorkerEvent) SetEvent(g_hWorkerEvent);
}

static void RequestSet(int value) {
    if (g_setRequest.exchange(value) < 0) g_pendingSets++;
    if (g_hWorkerEvent) SetEvent(g_hWorkerEvent);
}

// ---------------------------------------------------------------------------
// Adaptive brightness (power plan)
// ---------------------------------------------------------------------------

// Returns -1 if the setting can't be read.
static int ReadAdaptiveBrightness() {
    GUID* scheme = nullptr;
    if (PowerGetActiveScheme(nullptr, &scheme) != ERROR_SUCCESS) return -1;
    DWORD ac = 0, dc = 0;
    DWORD e1 = PowerReadACValueIndex(nullptr, scheme, &kGuidVideoSubgroup,
                                     &kGuidAdaptiveBrightness, &ac);
    DWORD e2 = PowerReadDCValueIndex(nullptr, scheme, &kGuidVideoSubgroup,
                                     &kGuidAdaptiveBrightness, &dc);
    LocalFree(scheme);
    if (e1 != ERROR_SUCCESS && e2 != ERROR_SUCCESS) return -1;
    SYSTEM_POWER_STATUS sps = {};
    bool onAc = GetSystemPowerStatus(&sps) && sps.ACLineStatus == 1;
    if (onAc && e1 == ERROR_SUCCESS) return ac ? 1 : 0;
    if (!onAc && e2 == ERROR_SUCCESS) return dc ? 1 : 0;
    return (e1 == ERROR_SUCCESS ? ac : dc) ? 1 : 0;
}

// Adaptive brightness is driven by the Sensor Monitoring Service (SensrSvc), which may be
// stopped; any authenticated user is allowed to start it.
static void StartSensorServices() {
    SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
    if (!scm) return;
    for (LPCWSTR name : {L"SensorService", L"SensrSvc"}) {
        SC_HANDLE svc = OpenServiceW(scm, name, SERVICE_START | SERVICE_QUERY_STATUS);
        if (!svc) continue;
        SERVICE_STATUS st = {};
        if (QueryServiceStatus(svc, &st) && st.dwCurrentState == SERVICE_STOPPED) {
            BOOL ok = StartServiceW(svc, 0, nullptr);
            Wh_Log(L"StartService(%s) -> %d (%u)", name, ok, ok ? 0 : GetLastError());
        }
        CloseServiceHandle(svc);
    }
    CloseServiceHandle(scm);
}

static bool WriteAdaptiveBrightness(bool enable) {
    GUID* scheme = nullptr;
    if (PowerGetActiveScheme(nullptr, &scheme) != ERROR_SUCCESS) return false;
    DWORD e1 = PowerWriteACValueIndex(nullptr, scheme, &kGuidVideoSubgroup,
                                      &kGuidAdaptiveBrightness, enable ? 1 : 0);
    DWORD e2 = PowerWriteDCValueIndex(nullptr, scheme, &kGuidVideoSubgroup,
                                      &kGuidAdaptiveBrightness, enable ? 1 : 0);
    // Re-applying the plan also re-applies its "Display brightness" value, which would
    // jump the screen to it (usually 100 %). Store the current level there first.
    int cur = g_cachedBrightness;
    if (cur >= 0) {
        SYSTEM_POWER_STATUS sps = {};
        bool onAc = GetSystemPowerStatus(&sps) && sps.ACLineStatus == 1;
        (onAc ? PowerWriteACValueIndex : PowerWriteDCValueIndex)(
            nullptr, scheme, &kGuidVideoSubgroup, &kGuidVideoBrightness, (DWORD)cur);
    }
    DWORD e3 = PowerSetActiveScheme(nullptr, scheme);
    g_adaptiveOn = enable ? 1 : 0;   // don't rely on the notification
    if (g_hWorkerEvent) SetEvent(g_hWorkerEvent);
    LocalFree(scheme);
    if (enable) StartSensorServices();
    Wh_Log(L"adaptive brightness -> %d (ac=%u dc=%u apply=%u)", enable, e1, e2, e3);
    return e1 == ERROR_SUCCESS || e2 == ERROR_SUCCESS;
}

// ---------------------------------------------------------------------------
// Panel window
// ---------------------------------------------------------------------------

struct Panel {
    HFONT font = nullptr;
    int fontDpi = 0;
    COLORREF textColor = 0;
    HTHEME thTrack = nullptr, thButton = nullptr, thFlyout = nullptr;
    int brightness = 100;   // shown value
    bool brightnessOk = true;
    int adaptive = 0;       // -1 unsupported
    bool hotThumb = false, hotCheck = false;
    bool dragging = false, pressCheck = false;
    int dragOffset = 0;
    int focusItem = 0;      // 0 slider, 1 checkbox
    bool showFocus = false;
    bool focused = false;
    bool tracking = false;
    DWORD lastUserSet = 0;
};

static Panel* GetPanel(HWND hwnd) { return (Panel*)GetWindowLongPtrW(hwnd, GWLP_USERDATA); }

// The slider is greyed out while Windows controls brightness (adaptive brightness on).
static bool SliderEnabled(const Panel* p) { return p->brightnessOk && p->adaptive != 1; }

static int GetWindowDpi(HWND hwnd) {
    int dpi = (int)GetDpiForWindow(hwnd);
    return dpi > 0 ? dpi : 96;
}

static void PanelOpenThemes(HWND hwnd, Panel* p) {
    if (p->thTrack) CloseThemeData(p->thTrack);
    if (p->thButton) CloseThemeData(p->thButton);
    if (p->thFlyout) CloseThemeData(p->thFlyout);
    p->thTrack = OpenThemeData(hwnd, VSCLASS_TRACKBAR);
    p->thButton = OpenThemeData(hwnd, VSCLASS_BUTTON);
    p->thFlyout = OpenThemeData(hwnd, L"Flyout");
    if (p->font) DeleteObject(p->font);
    p->fontDpi = GetWindowDpi(hwnd);
    p->font = CreateFlyoutFont(p->fontDpi);
    p->textColor = GetFlyoutTextColor();
}

static PanelLayout PanelGetLayout(HWND hwnd, Panel* p) {
    RECT rc;
    GetClientRect(hwnd, &rc);
    return ComputeLayout(p->font, p->fontDpi, rc.right);
}

static int ThumbCenterX(const PanelLayout& l, int value) {
    return l.thumbMin + MulDiv(l.thumbMax - l.thumbMin, value, 100);
}

static RECT ThumbRect(const PanelLayout& l, int value) {
    int cx = ThumbCenterX(l, value);
    return {cx - l.thumbW / 2, l.thumbTop, cx - l.thumbW / 2 + l.thumbW, l.thumbTop + l.thumbH};
}

static int ValueFromX(const PanelLayout& l, int x) {
    int v = MulDiv(x - l.thumbMin, 100, l.thumbMax - l.thumbMin);
    return v < 0 ? 0 : v > 100 ? 100 : v;
}

static void DrawSun(HDC hdc, const RECT& box, bool bright, bool enabled, int dpi) {
    using namespace Gdiplus;
    Graphics g(hdc);
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetPixelOffsetMode(PixelOffsetModeHalf);
    float cx = (box.left + box.right) / 2.0f;
    float cy = (box.top + box.bottom) / 2.0f;
    float s = dpi / 96.0f;
    float rCore = (bright ? 3.6f : 2.4f) * s;
    float rIn = (bright ? 5.0f : 3.8f) * s;
    float rOut = (bright ? 7.6f : 5.6f) * s;
    Color fill = !enabled ? Color(255, 200, 200, 200)
                 : bright ? Color(255, 255, 204, 0)
                          : Color(255, 236, 214, 140);
    Color line = !enabled ? Color(255, 150, 150, 150)
                 : bright ? Color(255, 214, 140, 0)
                          : Color(255, 160, 150, 120);
    Pen pen(line, (bright ? 1.4f : 1.1f) * s);
    pen.SetStartCap(LineCapRound);
    pen.SetEndCap(LineCapRound);
    for (int i = 0; i < 8; i++) {
        double a = i * 3.14159265358979 / 4;
        float dx = (float)cos(a), dy = (float)sin(a);
        g.DrawLine(&pen, cx + dx * rIn, cy + dy * rIn, cx + dx * rOut, cy + dy * rOut);
    }
    SolidBrush brush(fill);
    g.FillEllipse(&brush, cx - rCore, cy - rCore, rCore * 2, rCore * 2);
    Pen outline(line, 1.0f * s);
    g.DrawEllipse(&outline, cx - rCore, cy - rCore, rCore * 2, rCore * 2);
}

static void PanelPaint(HWND hwnd, Panel* p, HDC hdcTarget) {
    RECT rc;
    GetClientRect(hwnd, &rc);
    if (rc.right <= 0 || rc.bottom <= 0) return;

    HDC hdc = CreateCompatibleDC(hdcTarget);
    HBITMAP bmp = CreateCompatibleBitmap(hdcTarget, rc.right, rc.bottom);
    HGDIOBJ oldBmp = SelectObject(hdc, bmp);

    // Background: the same theme part DirectUI paints over the whole flyout.
    bool bgDone = false;
    if (p->thFlyout && g_hDui) {
        RECT rcDui;
        GetClientRect(g_hDui, &rcDui);
        MapWindowPoints(g_hDui, hwnd, (POINT*)&rcDui, 2);
        bgDone = SUCCEEDED(DrawThemeBackground(p->thFlyout, hdc, 6 /*FLYOUT_WINDOW*/, 0, &rcDui, &rc));
    }
    if (!bgDone) FillRect(hdc, &rc, GetSysColorBrush(COLOR_WINDOW));

    PanelLayout l = PanelGetLayout(hwnd, p);
    HGDIOBJ oldFont = SelectObject(hdc, p->font);
    SetBkMode(hdc, TRANSPARENT);

    // Divider (theme part used by the flyout's own atom(divider))
    if (g_settings.showDivider) {
        if (!p->thFlyout || FAILED(DrawThemeBackground(p->thFlyout, hdc, 5 /*FLYOUT_DIVIDER*/, 0, &l.divider, nullptr))) {
            FillRect(hdc, &l.divider, GetSysColorBrush(COLOR_3DLIGHT));
        }
    }

    // Label
    SetTextColor(hdc, SliderEnabled(p) ? p->textColor : GetSysColor(COLOR_GRAYTEXT));
    RECT r = l.label;
    DrawTextW(hdc, kLabelBrightness, -1, &r, DT_LEFT | DT_TOP | DT_SINGLELINE | DT_NOPREFIX | DT_END_ELLIPSIS);

    // Suns
    DrawSun(hdc, l.sunDim, false, SliderEnabled(p), l.dpi);
    DrawSun(hdc, l.sunBright, true, SliderEnabled(p), l.dpi);

    // Ticks (every 10 %)
    for (int v = 0; v <= 100; v += 10) {
        int x = ThumbCenterX(l, v);
        RECT t = {x, l.tickTop, x + std::max(1, Scale(1, l.dpi)), l.tickTop + l.tickLen};
        if (!p->thTrack || FAILED(DrawThemeBackground(p->thTrack, hdc, TKP_TICS, TSS_NORMAL, &t, nullptr))) {
            FillRect(hdc, &t, GetSysColorBrush(COLOR_BTNSHADOW));
        }
    }

    // Channel
    int ch = std::max(4, Scale(4, l.dpi));
    RECT track = {l.trackL, l.trackCy - ch / 2, l.trackR, l.trackCy - ch / 2 + ch};
    if (!p->thTrack || FAILED(DrawThemeBackground(p->thTrack, hdc, TKP_TRACK, TRS_NORMAL, &track, nullptr))) {
        DrawEdge(hdc, &track, EDGE_SUNKEN, BF_RECT);
    }

    // Thumb
    RECT thumb = ThumbRect(l, p->brightness);
    int ts = !SliderEnabled(p) ? TUBS_DISABLED
             : p->dragging                          ? TUBS_PRESSED
             : p->hotThumb                          ? TUBS_HOT
             : (p->focused && p->focusItem == 0)    ? TUBS_FOCUSED
                                                    : TUBS_NORMAL;
    if (!p->thTrack || FAILED(DrawThemeBackground(p->thTrack, hdc, TKP_THUMBBOTTOM, ts, &thumb, nullptr))) {
        DrawFrameControl(hdc, &thumb, DFC_BUTTON, DFCS_BUTTONPUSH);
    }
    if (p->focused && p->showFocus && p->focusItem == 0) {
        RECT f = {l.trackL - Scale(2, l.dpi), l.thumbTop - Scale(2, l.dpi), l.trackR + Scale(2, l.dpi),
                  l.tickTop + l.tickLen + Scale(1, l.dpi)};
        DrawFocusRect(hdc, &f);
    }

    // Checkbox
    bool cbEnabled = p->adaptive >= 0;
    int cbs;
    if (!cbEnabled) cbs = CBS_UNCHECKEDDISABLED;
    else {
        int base = p->adaptive == 1 ? CBS_CHECKEDNORMAL : CBS_UNCHECKEDNORMAL;
        cbs = base + ((p->pressCheck && p->hotCheck) ? 2 : (p->hotCheck || p->pressCheck) ? 1 : 0);
    }
    if (!p->thButton || FAILED(DrawThemeBackground(p->thButton, hdc, BP_CHECKBOX, cbs, &l.checkbox, nullptr))) {
        DrawFrameControl(hdc, &l.checkbox, DFC_BUTTON,
                         DFCS_BUTTONCHECK | (p->adaptive == 1 ? DFCS_CHECKED : 0) | (cbEnabled ? 0 : DFCS_INACTIVE));
    }
    SetTextColor(hdc, cbEnabled ? p->textColor : GetSysColor(COLOR_GRAYTEXT));
    r = l.checkText;
    RECT measured = r;
    DrawTextW(hdc, kLabelAdaptive, -1, &measured, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_CALCRECT);
    DrawTextW(hdc, kLabelAdaptive, -1, &r, DT_LEFT | DT_TOP | DT_SINGLELINE | DT_NOPREFIX | DT_END_ELLIPSIS);
    if (p->focused && p->showFocus && p->focusItem == 1) {
        RECT f = {r.left - Scale(1, l.dpi), r.top, std::min(measured.right, r.right) + Scale(1, l.dpi), r.bottom};
        DrawFocusRect(hdc, &f);
    }

    SelectObject(hdc, oldFont);
    BitBlt(hdcTarget, 0, 0, rc.right, rc.bottom, hdc, 0, 0, SRCCOPY);
    SelectObject(hdc, oldBmp);
    DeleteObject(bmp);
    DeleteDC(hdc);
}

static void PanelSetBrightness(HWND hwnd, Panel* p, int v, bool apply) {
    v = v < 0 ? 0 : v > 100 ? 100 : v;
    if (v == p->brightness) return;
    if (apply && !SliderEnabled(p)) return;
    p->brightness = v;
    InvalidateRect(hwnd, nullptr, FALSE);
    if (apply) {
        p->lastUserSet = GetTickCount();
        RequestSet(v);
    }
}

static void PanelToggleAdaptive(HWND hwnd, Panel* p) {
    if (p->adaptive < 0) return;
    bool enable = p->adaptive == 0;
    if (WriteAdaptiveBrightness(enable)) {
        int now = ReadAdaptiveBrightness();
        p->adaptive = now >= 0 ? now : (enable ? 1 : 0);
    }
    InvalidateRect(hwnd, nullptr, FALSE);
}

static void PanelRefresh(HWND hwnd, Panel* p) {
    int cached = g_cachedBrightness;
    if (cached >= 0 && !p->dragging) p->brightness = cached;
    p->brightnessOk = g_brightnessSupported;
    p->adaptive = ReadAdaptiveBrightness();
    g_adaptiveOn = p->adaptive == 1 ? 1 : 0;
    if (p->adaptive == 1) StartSensorServices();
    InvalidateRect(hwnd, nullptr, FALSE);
    RequestRead();
}

static void PanelUpdateHot(HWND hwnd, Panel* p, POINT pt) {
    PanelLayout l = PanelGetLayout(hwnd, p);
    RECT thumb = ThumbRect(l, p->brightness);
    bool hotThumb = SliderEnabled(p) && PtInRect(&thumb, pt);
    bool hotCheck = p->adaptive >= 0 && PtInRect(&l.checkHit, pt);
    if (hotThumb != p->hotThumb || hotCheck != p->hotCheck) {
        p->hotThumb = hotThumb;
        p->hotCheck = hotCheck;
        InvalidateRect(hwnd, nullptr, FALSE);
    }
    if (!p->tracking) {
        TRACKMOUSEEVENT tme = {sizeof(tme), TME_LEAVE, hwnd, 0};
        p->tracking = TrackMouseEvent(&tme);
    }
}

static LRESULT CALLBACK PanelWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    Panel* p = GetPanel(hwnd);
    switch (msg) {
        case WM_NCCREATE: {
            p = new Panel();
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)p);
            break;
        }
        case WM_CREATE:
            PanelOpenThemes(hwnd, p);
            PanelRefresh(hwnd, p);
            return 0;
        case WM_NCDESTROY:
            if (p) {
                if (p->thTrack) CloseThemeData(p->thTrack);
                if (p->thButton) CloseThemeData(p->thButton);
                if (p->thFlyout) CloseThemeData(p->thFlyout);
                if (p->font) DeleteObject(p->font);
                delete p;
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
            }
            if (g_hPanel == hwnd) g_hPanel = nullptr;
            break;
        case WM_THEMECHANGED:
        case WM_SETTINGCHANGE:
        case WM_DPICHANGED_AFTERPARENT:
            if (p) {
                PanelOpenThemes(hwnd, p);
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            break;
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT: {
            PAINTSTRUCT ps;
            HDC hdc = BeginPaint(hwnd, &ps);
            if (p) PanelPaint(hwnd, p, hdc);
            EndPaint(hwnd, &ps);
            return 0;
        }
        case WM_PRINTCLIENT:
            if (p) PanelPaint(hwnd, p, (HDC)wParam);
            return 0;
        case WM_APP_BRIGHTNESS:
            if (p) {
                bool ok = wParam != 0;
                bool changed = ok != p->brightnessOk;
                p->brightnessOk = ok;
                // Don't fight the user while dragging / while sets are in flight.
                if (ok && !p->dragging && g_pendingSets <= 0 &&
                    GetTickCount() - p->lastUserSet > 1500 && (int)lParam != p->brightness) {
                    p->brightness = (int)lParam;
                    changed = true;
                }
                if (changed) InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        case WM_APP_DESTROYPANEL:
            DestroyWindow(hwnd);
            return 0;
        case WM_TIMER:
            if (wParam == 1 && p && IsWindowVisible(hwnd) && !p->dragging) RequestRead();
            return 0;
        case WM_SHOWWINDOW:
            if (wParam) SetTimer(hwnd, 1, 1000, nullptr);
            else KillTimer(hwnd, 1);
            break;
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
        case WM_MOUSEMOVE: {
            if (!p) break;
            POINT pt = {GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
            if (p->dragging) {
                PanelLayout l = PanelGetLayout(hwnd, p);
                PanelSetBrightness(hwnd, p, ValueFromX(l, pt.x - p->dragOffset), true);
            } else {
                PanelUpdateHot(hwnd, p, pt);
            }
            return 0;
        }
        case WM_MOUSELEAVE:
            if (p) {
                p->tracking = false;
                if (p->hotThumb || p->hotCheck) {
                    p->hotThumb = p->hotCheck = false;
                    InvalidateRect(hwnd, nullptr, FALSE);
                }
            }
            return 0;
        case WM_LBUTTONDOWN:
        case WM_LBUTTONDBLCLK: {
            if (!p) break;
            POINT pt = {GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
            PanelLayout l = PanelGetLayout(hwnd, p);            SetFocus(hwnd);
            p->showFocus = false;
            RECT thumb = ThumbRect(l, p->brightness);
            RECT slider = {l.trackL - Scale(2, l.dpi), l.thumbTop - Scale(3, l.dpi), l.trackR + Scale(2, l.dpi),
                           l.tickTop + l.tickLen + Scale(2, l.dpi)};
            if (SliderEnabled(p) && PtInRect(&thumb, pt)) {
                p->focusItem = 0;
                p->dragging = true;
                p->dragOffset = pt.x - ThumbCenterX(l, p->brightness);
                SetCapture(hwnd);
                InvalidateRect(hwnd, nullptr, FALSE);
            } else if (SliderEnabled(p) && PtInRect(&slider, pt)) {
                p->focusItem = 0;
                p->dragging = true;
                p->dragOffset = 0;
                SetCapture(hwnd);
                PanelSetBrightness(hwnd, p, ValueFromX(l, pt.x), true);
                InvalidateRect(hwnd, nullptr, FALSE);
            } else if (p->adaptive >= 0 && PtInRect(&l.checkHit, pt)) {
                p->focusItem = 1;
                p->pressCheck = true;
                p->hotCheck = true;
                SetCapture(hwnd);
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        }
        case WM_LBUTTONUP: {
            if (!p) break;
            POINT pt = {GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
            if (p->dragging) {
                p->dragging = false;
                ReleaseCapture();
                InvalidateRect(hwnd, nullptr, FALSE);
            } else if (p->pressCheck) {
                p->pressCheck = false;
                ReleaseCapture();
                PanelLayout l = PanelGetLayout(hwnd, p);
                if (PtInRect(&l.checkHit, pt)) PanelToggleAdaptive(hwnd, p);
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            PanelUpdateHot(hwnd, p, pt);
            return 0;
        }
        case WM_CAPTURECHANGED:
            if (p && (HWND)lParam != hwnd && (p->dragging || p->pressCheck)) {
                p->dragging = false;
                p->pressCheck = false;
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        case WM_MOUSEWHEEL:
            if (p && SliderEnabled(p)) {
                int delta = GET_WHEEL_DELTA_WPARAM(wParam);
                PanelSetBrightness(hwnd, p, p->brightness + (delta > 0 ? 10 : -10), true);
            }
            return 0;
        case WM_SETFOCUS:
            if (p) {
                p->focused = true;
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        case WM_KILLFOCUS:
            if (p) {
                p->focused = false;
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        case WM_GETDLGCODE:
            return DLGC_WANTARROWS | DLGC_WANTCHARS;
        case WM_KEYDOWN:
            if (!p) break;
            p->showFocus = true;
            switch (wParam) {
                case VK_TAB:
                    p->focusItem = p->focusItem ? 0 : 1;
                    break;
                case VK_LEFT: case VK_DOWN:
                    if (p->focusItem == 0) PanelSetBrightness(hwnd, p, p->brightness - 1, true);
                    break;
                case VK_RIGHT: case VK_UP:
                    if (p->focusItem == 0) PanelSetBrightness(hwnd, p, p->brightness + 1, true);
                    break;
                case VK_PRIOR:
                    if (p->focusItem == 0) PanelSetBrightness(hwnd, p, p->brightness + 10, true);
                    break;
                case VK_NEXT:
                    if (p->focusItem == 0) PanelSetBrightness(hwnd, p, p->brightness - 10, true);
                    break;
                case VK_HOME:
                    if (p->focusItem == 0) PanelSetBrightness(hwnd, p, 0, true);
                    break;
                case VK_END:
                    if (p->focusItem == 0) PanelSetBrightness(hwnd, p, 100, true);
                    break;
                case VK_SPACE:
                    if (p->focusItem == 1) PanelToggleAdaptive(hwnd, p);
                    break;
                case VK_ESCAPE:
                    // Let the flyout handle it (it closes on Esc).
                    if (g_hDui) SetFocus(g_hDui);
                    return 0;
            }
            InvalidateRect(hwnd, nullptr, FALSE);
            return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

// ---------------------------------------------------------------------------
// Flyout integration
// ---------------------------------------------------------------------------

// Bold title + status line, painted over atom(w7batthead) (double buffered).
static LRESULT CALLBACK HeaderWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_ERASEBKGND:
            return 1;
        case WM_NCHITTEST:
            return HTTRANSPARENT;
        case WM_NCDESTROY:
            if (g_hHeader == hwnd) g_hHeader = nullptr;
            break;
        case WM_PAINT:
        case WM_PRINTCLIENT: {
            PAINTSTRUCT ps;
            HDC target = msg == WM_PAINT ? BeginPaint(hwnd, &ps) : (HDC)wParam;
            RECT rc;
            GetClientRect(hwnd, &rc);
            int dpi = GetWindowDpi(hwnd);
            HDC hdc = CreateCompatibleDC(target);
            HBITMAP bmp = CreateCompatibleBitmap(target, std::max(1L, rc.right), std::max(1L, rc.bottom));
            HGDIOBJ oldBmp = SelectObject(hdc, bmp);
            bool bg = false;
            if (HTHEME th = OpenThemeData(hwnd, L"Flyout")) {
                if (g_hDui) {
                    RECT rcDui;
                    GetClientRect(g_hDui, &rcDui);
                    MapWindowPoints(g_hDui, hwnd, (POINT*)&rcDui, 2);
                    bg = SUCCEEDED(DrawThemeBackground(th, hdc, 6, 0, &rcDui, &rc));
                }
                CloseThemeData(th);
            }
            if (!bg) FillRect(hdc, &rc, GetSysColorBrush(COLOR_WINDOW));
            HFONT body = CreateFlyoutFont(dpi);
            LOGFONTW lf;
            GetObjectW(body, sizeof(lf), &lf);
            lf.lfWeight = FW_BOLD;
            HFONT bold = CreateFontIndirectW(&lf);
            HGDIOBJ oldFont = SelectObject(hdc, body);
            TEXTMETRICW tm;
            GetTextMetricsW(hdc, &tm);
            int gap = Scale(2, dpi);
            int y = (rc.bottom - (tm.tmHeight * 2 + gap)) / 2;
            SetBkMode(hdc, TRANSPARENT);
            SetTextColor(hdc, GetFlyoutTextColor());
            RECT r1 = {0, y, rc.right, y + tm.tmHeight};
            SelectObject(hdc, bold);
            DrawTextW(hdc, GetHeaderTitle(), -1, &r1, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_END_ELLIPSIS);
            RECT r2 = {0, y + tm.tmHeight + gap, rc.right, y + tm.tmHeight * 2 + gap};
            SelectObject(hdc, body);
            WCHAR fallback[64] = L"";
            if (GetChargingText(fallback, ARRAYSIZE(fallback))) {
                wcsncpy_s(g_statusText, fallback, _TRUNCATE);   // always fresh on repaint
            } else if (!g_statusText[0]) {
                SYSTEM_POWER_STATUS sps = {};
                if (GetSystemPowerStatus(&sps) && sps.BatteryLifePercent <= 100)
                    swprintf_s(fallback, L"%u%% remaining", sps.BatteryLifePercent);
            }
            DrawTextW(hdc, g_statusText[0] ? g_statusText : fallback, -1, &r2, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_END_ELLIPSIS);
            SelectObject(hdc, oldFont);
            DeleteObject(bold);
            DeleteObject(body);
            BitBlt(target, 0, 0, rc.right, rc.bottom, hdc, 0, 0, SRCCOPY);
            SelectObject(hdc, oldBmp);
            DeleteObject(bmp);
            DeleteDC(hdc);
            if (msg == WM_PAINT) EndPaint(hwnd, &ps);
            return 0;
        }
        case WM_APP_DESTROYPANEL:
            DestroyWindow(hwnd);
            return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

static void PlaceChild(HWND* phwnd, LPCWSTR cls, DWORD style, void* el) {
    RECT rc;
    bool okRect = GetElementRect(el, &rc);    if (!okRect) {
        if (*phwnd && IsWindowVisible(*phwnd)) ShowWindow(*phwnd, SW_HIDE);
        return;
    }
    if (!*phwnd) {
        *phwnd = CreateWindowExW(0, cls, L"", WS_CHILD | WS_CLIPSIBLINGS | style, rc.left, rc.top,
                                 rc.right - rc.left, rc.bottom - rc.top, g_hDui, nullptr, g_hInst, nullptr);
        if (!*phwnd) return;
        SetWindowPos(*phwnd, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
    RECT cur;
    GetWindowRect(*phwnd, &cur);
    MapWindowPoints(nullptr, g_hDui, (POINT*)&cur, 2);
    if (!EqualRect(&cur, &rc)) {
        SetWindowPos(*phwnd, nullptr, rc.left, rc.top, rc.right - rc.left, rc.bottom - rc.top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
    }
    if (!IsWindowVisible(*phwnd)) ShowWindow(*phwnd, SW_SHOWNA);
}

static void UpdatePanel() {
    if (!g_hDui || !IsWindow(g_hDui)) return;
    PlaceChild(&g_hHeader, kHeaderClass, 0, g_headEl);
    RECT rc;
    bool have = GetSpacerRect(&rc);
    if (!have) {
        if (g_hPanel && IsWindowVisible(g_hPanel)) ShowWindow(g_hPanel, SW_HIDE);
        return;
    }
    if (!g_hPanel) {
        g_hPanel = CreateWindowExW(0, kPanelClass, L"", WS_CHILD | WS_CLIPSIBLINGS | WS_TABSTOP,
                                   rc.left, rc.top, rc.right - rc.left, rc.bottom - rc.top, g_hDui,
                                   nullptr, g_hInst, nullptr);
        if (!g_hPanel) return;
        SetWindowPos(g_hPanel, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
    RECT cur;
    GetWindowRect(g_hPanel, &cur);
    MapWindowPoints(nullptr, g_hDui, (POINT*)&cur, 2);
    if (!EqualRect(&cur, &rc)) {
        SetWindowPos(g_hPanel, nullptr, rc.left, rc.top, rc.right - rc.left, rc.bottom - rc.top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
    }
    if (!IsWindowVisible(g_hPanel)) ShowWindow(g_hPanel, SW_SHOWNA);
}

static LRESULT CALLBACK DuiSubclassProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam,
                                        DWORD_PTR) {
    switch (msg) {
        case WM_PAINT:
        case WM_SIZE:
            UpdatePanel();
            break;
        case WM_APP_REPOSITION:
            UpdatePanel();
            return 0;
        case WM_NCDESTROY:
            if (g_hPanel) {
                // child is destroyed by the system
                g_hPanel = nullptr;
            }
            g_hDui = nullptr;
            g_spacer = nullptr;
            g_hHeader = nullptr;
            g_headEl = nullptr;
            break;
    }
    return DefSubclassProc(hwnd, msg, wParam, lParam);
}

static void OnFlyoutShown(HWND hFlyout) {
    HWND dui = FindWindowExW(hFlyout, nullptr, L"DirectUIHWND", nullptr);
    if (!dui) return;
    if (!g_spacer) {
        // Mod reloaded while the flyout already existed: recover the DirectUI root.
        void* root = GetPropW(hFlyout, kRootProp);
        if (root) {
            HideStockElements(root);
            EnsureSpacer(root);
        }
    }
    UpdateBatteryHeader(GetPropW(hFlyout, kRootProp));
    if (dui != g_hDui) {
        g_hDui = dui;
        WindhawkUtils::SetWindowSubclassFromAnyThread(dui, DuiSubclassProc, 0);
    }
    UpdatePanel();
    if (g_hPanel) {
        Panel* p = GetPanel(g_hPanel);
        if (p) PanelRefresh(g_hPanel, p);
    }
    PostMessageW(dui, WM_APP_REPOSITION, 0, 0);
}

static LRESULT CALLBACK FlyoutSubclassProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam,
                                           DWORD_PTR) {
    switch (msg) {
        case WM_SHOWWINDOW:
            if (wParam) {
                LRESULT r = DefSubclassProc(hwnd, msg, wParam, lParam);
                OnFlyoutShown(hwnd);
                return r;
            }
            break;
        case WM_WINDOWPOSCHANGED: {
            LRESULT r = DefSubclassProc(hwnd, msg, wParam, lParam);
            const WINDOWPOS* wp = (const WINDOWPOS*)lParam;
            if ((wp->flags & SWP_SHOWWINDOW) || (IsWindowVisible(hwnd) && !(wp->flags & SWP_NOSIZE))) {
                OnFlyoutShown(hwnd);
            }
            return r;
        }
        case WM_NCDESTROY:
            if (g_hFlyout == hwnd) g_hFlyout = nullptr;
            break;
    }
    return DefSubclassProc(hwnd, msg, wParam, lParam);
}

static void AttachFlyout(HWND hwnd) {
    if (g_hFlyout == hwnd) return;
    g_hFlyout = hwnd;
    WindhawkUtils::SetWindowSubclassFromAnyThread(hwnd, FlyoutSubclassProc, 0);
    Wh_Log(L"BatMeterFlyout attached: %p", hwnd);
}

// The flyout may already exist when the mod is (re)loaded. It lives in a non-default
// z-order band, so FindWindow can't see it; walk this process' threads instead.
static void AttachExistingFlyout() {
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snap == INVALID_HANDLE_VALUE) return;
    THREADENTRY32 te = {sizeof(te)};
    DWORD pid = GetCurrentProcessId();
    for (BOOL ok = Thread32First(snap, &te); ok && !g_hFlyout; ok = Thread32Next(snap, &te)) {
        if (te.th32OwnerProcessID != pid) continue;
        EnumThreadWindows(te.th32ThreadID, [](HWND hwnd, LPARAM) -> BOOL {
            WCHAR cls[32];
            if (GetClassNameW(hwnd, cls, ARRAYSIZE(cls)) && _wcsicmp(cls, L"BatMeterFlyout") == 0) {
                AttachFlyout(hwnd);
                return FALSE;
            }
            return TRUE;
        }, 0);
    }
    CloseHandle(snap);
}

using CreateWindowInBand_t = HWND(WINAPI*)(DWORD, LPCWSTR, LPCWSTR, DWORD, int, int, int, int, HWND,
                                           HMENU, HINSTANCE, LPVOID, DWORD);
static CreateWindowInBand_t CreateWindowInBand_orig;
static HWND WINAPI CreateWindowInBand_hook(DWORD exStyle, LPCWSTR cls, LPCWSTR name, DWORD style,
                                           int x, int y, int cx, int cy, HWND parent, HMENU menu,
                                           HINSTANCE inst, LPVOID param, DWORD band) {
    HWND hwnd = CreateWindowInBand_orig(exStyle, cls, name, style, x, y, cx, cy, parent, menu, inst,
                                        param, band);
    if (hwnd && ((ULONG_PTR)cls >> 16) && _wcsicmp(cls, L"BatMeterFlyout") == 0) {
        AttachFlyout(hwnd);
    }
    return hwnd;
}

using CreateWindowExW_t = decltype(&CreateWindowExW);
static CreateWindowExW_t CreateWindowExW_orig;
static HWND WINAPI CreateWindowExW_hook(DWORD exStyle, LPCWSTR cls, LPCWSTR name, DWORD style, int x,
                                        int y, int cx, int cy, HWND parent, HMENU menu,
                                        HINSTANCE inst, LPVOID param) {
    HWND hwnd = CreateWindowExW_orig(exStyle, cls, name, style, x, y, cx, cy, parent, menu, inst,
                                     param);
    if (hwnd && ((ULONG_PTR)cls >> 16) && _wcsicmp(cls, L"BatMeterFlyout") == 0) {
        AttachFlyout(hwnd);
    }
    return hwnd;
}

// ---------------------------------------------------------------------------
// DirectUI markup injection
// ---------------------------------------------------------------------------

static std::wstring g_patchedXml;

// Width the stock flyout has with its warning text (the block keeps it when the text is hidden).
static const int kFlyoutMinWidthRp = 260;

static int ComputeSpacerHeightRp() {
    int dpi = (int)GetDpiForSystem();
    if (dpi <= 0) dpi = 96;
    HFONT f = CreateFlyoutFont(dpi);
    PanelLayout l = ComputeLayout(f, dpi, Scale(260, dpi));
    DeleteObject(f);
    return (l.height * 96 + dpi - 1) / dpi;
}

// Header height: two body-font lines + 2rp gap + 5rp top/bottom, in rp.
static int ComputeHeaderHeightRp() {
    int dpi = (int)GetDpiForSystem();
    if (dpi <= 0) dpi = 96;
    HFONT f = CreateFlyoutFont(dpi);
    HDC hdc = GetDC(nullptr);
    HGDIOBJ o = SelectObject(hdc, f);
    TEXTMETRICW tm;
    GetTextMetricsW(hdc, &tm);
    SelectObject(hdc, o);
    ReleaseDC(nullptr, hdc);
    DeleteObject(f);
    int px = tm.tmHeight * 2 + Scale(2 + 10, dpi);
    return (px * 96 + dpi - 1) / dpi;
}

// In the main battery template: the icon is centred with no extra left padding (on the
// 16rp grid like Action Center), stobject's description leaves the layout and an empty
// atom(w7batthead) reserves the area the mod draws the two text lines into.
static void PatchBatteryHeader(std::wstring& xml) {
    size_t tpl = xml.find(L"'MainBatteryElement'");
    if (tpl == std::wstring::npos) return;
    size_t next = xml.find(L"resid", tpl + 20);   // end of this template
    if (next == std::wstring::npos) next = xml.size();
    size_t icon = xml.find(L"atom(BatteryIcon)", tpl);
    size_t desc = xml.find(L"atom(BatteryDescription)", tpl);
    if (icon == std::wstring::npos || desc == std::wstring::npos || desc > next) return;
    // description: LayoutPos 'client' -> 'none'
    size_t lp = xml.find(L"'client'", desc);
    size_t descEnd = xml.find(L"/>", desc);
    if (lp == std::wstring::npos || lp > descEnd) return;
    xml.replace(lp, 8, L"'none'");
    size_t descStart = xml.rfind(L"<element", desc);
    WCHAR head[200];
    swprintf_s(head, L"<element id='atom(w7batthead)' LayoutPos='client' Height='%drp'/>\n",
               ComputeHeaderHeightRp());
    xml.insert(descStart, head);
    // icon: centred, 0rp left / 10rp right padding
    size_t iconEnd = xml.find(L"/>", icon);
    size_t pad = xml.find(L"rect(5rp,5rp,5rp,5rp)", icon);
    if (pad != std::wstring::npos && pad < iconEnd) {
        xml.replace(pad, 21, L"rect(0rp,5rp,10rp,5rp)");
    }
    xml.insert(icon + 17, L"' contentalign='middleleft");
}

static HRESULT WINAPI SetXMLFromResource_hook(void* pThis, UINT id, HINSTANCE hRes, HINSTANCE hCtl) {
    HMODULE stobject = GetModuleHandleW(L"stobject.dll");
    Wh_Log(L"SetXMLFromResource id=%u hRes=%p stobject=%p", id, hRes, stobject);
    if (id == 500 && stobject && hRes == stobject && pSetXML) {
        HRSRC rs = FindResourceW(hRes, MAKEINTRESOURCEW(id), L"UIFILE");
        HGLOBAL hg = rs ? LoadResource(hRes, rs) : nullptr;
        const char* data = hg ? (const char*)LockResource(hg) : nullptr;
        DWORD size = rs ? SizeofResource(hRes, rs) : 0;
        if (data && size) {
            std::wstring xml;
            if (size >= 2 && (BYTE)data[0] == 0xFF && (BYTE)data[1] == 0xFE) {
                xml.assign((const WCHAR*)(data + 2), (size - 2) / sizeof(WCHAR));
            } else {
                int skip = (size >= 3 && (BYTE)data[0] == 0xEF && (BYTE)data[1] == 0xBB && (BYTE)data[2] == 0xBF) ? 3 : 0;
                int n = MultiByteToWideChar(CP_UTF8, 0, data + skip, size - skip, nullptr, 0);
                xml.resize(n);
                MultiByteToWideChar(CP_UTF8, 0, data + skip, size - skip, xml.data(), n);
            }
            size_t pos = xml.find(L"atom(links)");
            size_t end = pos != std::wstring::npos ? xml.find(L"/>", pos) : std::wstring::npos;
            if (end != std::wstring::npos && xml.find(L"PowerFlyout") != std::wstring::npos) {
                WCHAR spacer[200];
                swprintf_s(spacer,
                           L"\n<element id='atom(%s)' LayoutPos='bottom' Height='%drp' Width='%drp' Accessible='false'/>",
                           kSpacerId, ComputeSpacerHeightRp(), kFlyoutMinWidthRp);
                xml.insert(end + 2, spacer);
                PatchBatteryHeader(xml);
                g_patchedXml = std::move(xml);
#ifdef W7B_FILE_LOG
                {
                    WCHAR p[MAX_PATH];
                    ExpandEnvironmentStringsW(L"%TEMP%\\w7bright.xml", p, MAX_PATH);
                    FILE* f = _wfopen(p, L"wb");
                    if (f) { fwrite(g_patchedXml.data(), 2, g_patchedXml.size(), f); fclose(f); }
                }
#endif
                HRESULT hr = pSetXML(pThis, g_patchedXml.c_str(), hRes, hCtl);
                Wh_Log(L"Patched stobject UIFILE 500: hr=%08X", hr);
                if (SUCCEEDED(hr)) {
                    g_stobjParser = pThis;
                    return hr;
                }
            }
        }
        Wh_Log(L"Failed to patch stobject UIFILE, using original");
    }
    return pSetXMLFromResource_orig(pThis, id, hRes, hCtl);
}

static HRESULT WINAPI CreateElement_hook(void* pThis, LPCWSTR resid, void* pSubstitute, void* pParent,
                                         DWORD* pdwDefer, void** ppElement) {
    HRESULT hr = pCreateElement_orig(pThis, resid, pSubstitute, pParent, pdwDefer, ppElement);
    if (SUCCEEDED(hr) && ppElement && *ppElement) {
        HideStockElements(*ppElement);
        UpdateBatteryHeader(*ppElement);
    }
    if (FAILED(hr) || !ppElement || !*ppElement || !((ULONG_PTR)resid >> 16) ||
        _wcsicmp(resid, L"main") != 0) {
        return hr;
    }
    void* root = *ppElement;
    // Only the battery flyout root (PowerFlyout) has these.
    if (!pFindDescendent(root, pStrToID(L"links")) ||
        !pFindDescendent(root, pStrToID(L"CompositeBattery"))) {
        return hr;
    }
    // The root lives as long as the flyout window (the markup is re-parsed into the same
    // root); remember it on the window so a reloaded mod can find the block again.
    if (g_hFlyout) SetPropW(g_hFlyout, kRootProp, root);
    EnsureSpacer(root);
    return hr;
}

static void* EnsureSpacer(void* root) {
    void* spacer = pFindDescendent(root, pStrToID(kSpacerId));
    if (!spacer && pElementCreate && pElementAdd && pSetLayoutPos && pSetHeight) {
        // The UIFILE was parsed before the mod was loaded: add the block in code.
        // Appended after atom(links), BorderLayout docks it right above the links.
        if (SUCCEEDED(pElementCreate(0, root, nullptr, &spacer)) && spacer) {
            int dpi = (int)GetDpiForSystem();
            pSetLayoutPos(spacer, 3 /*BLP_Bottom*/);
            pSetHeight(spacer, MulDiv(ComputeSpacerHeightRp(), dpi, 96));
            if (pSetWidth) pSetWidth(spacer, MulDiv(kFlyoutMinWidthRp, dpi, 96));
            if (pSetID) pSetID(spacer, kSpacerId);
            if (FAILED(pElementAdd(root, spacer))) spacer = nullptr;
        } else {
            spacer = nullptr;
        }
    }
    g_spacer = spacer;
    Wh_Log(L"PowerFlyout root %p, spacer %p", root, spacer);
    return spacer;
}

// ---------------------------------------------------------------------------
// Init / uninit
// ---------------------------------------------------------------------------

// Name of the DirectUI DLL (dui*.dll) in a module's import / delay-import tables.
static bool FindDuiImport(HMODULE mod, WCHAR* out, size_t cch) {
    auto base = (const BYTE*)mod;
    auto dos = (const IMAGE_DOS_HEADER*)base;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return false;
    auto nt = (const IMAGE_NT_HEADERS*)(base + dos->e_lfanew);
    auto check = [&](DWORD rvaName) -> bool {
        const char* name = (const char*)(base + rvaName);
        if (_strnicmp(name, "dui", 3) != 0 || !strchr(name, '.')) return false;
        if (_stricmp(name, "pnidui.dll") == 0) return false;
        MultiByteToWideChar(CP_ACP, 0, name, -1, out, (int)cch);
        return true;
    };
    const IMAGE_DATA_DIRECTORY& imp = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (imp.VirtualAddress) {
        for (auto d = (const IMAGE_IMPORT_DESCRIPTOR*)(base + imp.VirtualAddress); d->Name; d++) {
            if (check(d->Name)) return true;
        }
    }
    const IMAGE_DATA_DIRECTORY& dl = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_DELAY_IMPORT];
    if (dl.VirtualAddress) {
        for (auto d = (const IMAGE_DELAYLOAD_DESCRIPTOR*)(base + dl.VirtualAddress); d->DllNameRVA; d++) {
            if (check(d->DllNameRVA)) return true;
        }
    }
    return false;
}

template <typename T>
static bool GetDuiProc(HMODULE dui, const char* name, T* out) {
    *out = (T)GetProcAddress(dui, name);
    if (!*out) Wh_Log(L"dui70 export missing: %S", name);
    return *out != nullptr;
}

void Wh_ModSettingsChanged() {
    LoadSettings();
    if (g_hPanel) InvalidateRect(g_hPanel, nullptr, FALSE);
}

BOOL Wh_ModInit() {
    Wh_Log(L"Init");
    LoadSettings();
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       (LPCWSTR)&Wh_ModInit, &g_hInst);

    // stobject.dll may come from another Windows build and import a renamed copy of
    // DirectUI (e.g. dui16.dll for the 1607 stobject); hook the one it really uses.
    WCHAR duiName[64] = L"dui70.dll";
    HMODULE stobject = LoadLibraryExW(L"stobject.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (stobject) FindDuiImport(stobject, duiName, ARRAYSIZE(duiName));
    HMODULE dui = LoadLibraryExW(duiName, nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    Wh_Log(L"DirectUI module used by stobject: %s (%p)", duiName, dui);
    if (!dui) {
        return FALSE;
    }
    bool ok = true;
    // DirectUI resolves atom(...) ids through the process-local atom table.
    pStrToID = [](LPCWSTR s) -> ATOM {
        ATOM a = FindAtomW(s);
        return a ? a : AddAtomW(s);
    };
    ok &= GetDuiProc(dui, "?FindDescendent@Element@DirectUI@@QEAAPEAV12@G@Z", &pFindDescendent);
    ok &= GetDuiProc(dui, "?GetParent@Element@DirectUI@@QEAAPEAV12@XZ", &pGetParent);
    ok &= GetDuiProc(dui, "?GetLocation@Element@DirectUI@@QEAAPEBUtagPOINT@@PEAPEAVValue@2@@Z", &pGetLocation);
    ok &= GetDuiProc(dui, "?GetExtent@Element@DirectUI@@QEAAPEBUtagSIZE@@PEAPEAVValue@2@@Z", &pGetExtent);
    ok &= GetDuiProc(dui, "?Release@Value@DirectUI@@QEAAXXZ", &pValueRelease);
    ok &= GetDuiProc(dui, "?SetXML@DUIXmlParser@DirectUI@@QEAAJPEBGPEAUHINSTANCE__@@1@Z", &pSetXML);
    GetDuiProc(dui, "?GetVisible@Element@DirectUI@@QEAA_NXZ", &pGetVisible);
    GetDuiProc(dui, "?Create@Element@DirectUI@@SAJIPEAV12@PEAKPEAPEAV12@@Z", &pElementCreate);
    GetDuiProc(dui, "?Add@Element@DirectUI@@QEAAJPEAV12@@Z", &pElementAdd);
    GetDuiProc(dui, "?SetLayoutPos@Element@DirectUI@@QEAAJH@Z", &pSetLayoutPos);
    GetDuiProc(dui, "?SetHeight@Element@DirectUI@@QEAAJH@Z", &pSetHeight);
    GetDuiProc(dui, "?SetID@Element@DirectUI@@QEAAJPEBG@Z", &pSetID);
    GetDuiProc(dui, "?SetWidth@Element@DirectUI@@QEAAJH@Z", &pSetWidth);
    GetDuiProc(dui, "?SetContentString@Element@DirectUI@@QEAAJPEBG@Z", &pSetContentString);
    GetDuiProc(dui, "?GetID@Element@DirectUI@@QEAAGXZ", &pGetID);
    if (pSetContentString && pGetID) {
        Wh_SetFunctionHook((void*)pSetContentString, (void*)SetContentString_hook, (void**)&pSetContentString_orig);
    }
    void* pSetXMLFromResource = (void*)GetProcAddress(
        dui, "?SetXMLFromResource@DUIXmlParser@DirectUI@@QEAAJIPEAUHINSTANCE__@@0@Z");
    void* pCreateElement = (void*)GetProcAddress(
        dui, "?CreateElement@DUIXmlParser@DirectUI@@QEAAJPEBGPEAVElement@2@1PEAKPEAPEAV32@@Z");
    if (!ok || !pSetXMLFromResource || !pCreateElement) {
        Wh_Log(L"Required DirectUI exports not found");
        return FALSE;
    }
    Wh_SetFunctionHook(pSetXMLFromResource, (void*)SetXMLFromResource_hook, (void**)&pSetXMLFromResource_orig);
    Wh_SetFunctionHook(pCreateElement, (void*)CreateElement_hook, (void**)&pCreateElement_orig);
    GetDuiProc(dui, "?GetID@Element@DirectUI@@QEAAGXZ", &pGetID);
    void* pSetVisible = (void*)GetProcAddress(dui, "?SetVisible@Element@DirectUI@@QEAAJ_N@Z");
    if (pSetVisible && pGetID) {
        Wh_SetFunctionHook(pSetVisible, (void*)SetVisible_hook, (void**)&pSetVisible_orig);
    }

    HMODULE user32 = GetModuleHandleW(L"user32.dll");
    void* pCreateWindowInBand = (void*)GetProcAddress(user32, "CreateWindowInBand");
    if (pCreateWindowInBand) {
        Wh_SetFunctionHook(pCreateWindowInBand, (void*)CreateWindowInBand_hook, (void**)&CreateWindowInBand_orig);
    }
    Wh_SetFunctionHook((void*)CreateWindowExW, (void*)CreateWindowExW_hook, (void**)&CreateWindowExW_orig);

    Gdiplus::GdiplusStartupInput gsi;
    Gdiplus::GdiplusStartup(&g_gdiplusToken, &gsi, nullptr);

    WNDCLASSEXW wc = {sizeof(wc)};
    wc.style = CS_DBLCLKS;
    wc.lpfnWndProc = PanelWndProc;
    wc.hInstance = g_hInst;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kPanelClass;
    RegisterClassExW(&wc);
    wc.style = 0;
    wc.lpfnWndProc = HeaderWndProc;
    wc.lpszClassName = kHeaderClass;
    RegisterClassExW(&wc);

    g_hWorkerEvent = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    g_hWorker = CreateThread(nullptr, 0, WorkerThread, nullptr, 0, nullptr);
    RequestRead();  // warm up WMI + cache

    g_adaptiveOn = ReadAdaptiveBrightness() == 1;
    DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS dn = {PowerSettingCallback, nullptr};
    PowerSettingRegisterNotification(&kGuidAdaptiveBrightness, DEVICE_NOTIFY_CALLBACK, &dn,
                                     (PHPOWERNOTIFY)&g_hPowerNotify);
    return TRUE;
}

void Wh_ModAfterInit() {
    AttachExistingFlyout();
}

void Wh_ModUninit() {
    Wh_Log(L"Uninit");
    // Remove the parent subclasses before destroying children, so a queued
    // paint cannot recreate a child whose window procedure lives in this DLL.
    if (g_hFlyout && IsWindow(g_hFlyout)) WindhawkUtils::RemoveWindowSubclassFromAnyThread(g_hFlyout, FlyoutSubclassProc);
    if (g_hDui && IsWindow(g_hDui)) WindhawkUtils::RemoveWindowSubclassFromAnyThread(g_hDui, DuiSubclassProc);
    // Destruction must finish on the owning thread before returning to Windhawk.
    if (g_hPanel && IsWindow(g_hPanel)) SendMessageW(g_hPanel, WM_APP_DESTROYPANEL, 0, 0);
    if (g_hHeader && IsWindow(g_hHeader)) SendMessageW(g_hHeader, WM_APP_DESTROYPANEL, 0, 0);
    g_hHeader = nullptr;
    g_headEl = nullptr;
    g_hPanel = nullptr;
    g_hDui = nullptr;
    g_hFlyout = nullptr;
    g_spacer = nullptr;

    if (g_hPowerNotify) {
        PowerSettingUnregisterNotification(g_hPowerNotify);
        g_hPowerNotify = nullptr;
    }
    g_workerStop = true;
    if (g_hWorkerEvent) SetEvent(g_hWorkerEvent);
    if (g_hWorker) {
        WaitForSingleObject(g_hWorker, INFINITE);
        CloseHandle(g_hWorker);
        g_hWorker = nullptr;
    }
    if (g_hWorkerEvent) {
        CloseHandle(g_hWorkerEvent);
        g_hWorkerEvent = nullptr;
    }
    UnregisterClassW(kPanelClass, g_hInst);
    UnregisterClassW(kHeaderClass, g_hInst);
    if (g_gdiplusToken) Gdiplus::GdiplusShutdown(g_gdiplusToken);
}
