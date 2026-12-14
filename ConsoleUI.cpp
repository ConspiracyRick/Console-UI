#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN

#include <windows.h>
#include <objidl.h>
#include <shellapi.h>
#include <mmsystem.h>
#include <xinput.h>
#include <gdiplus.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "gdiplus.lib")
#pragma comment(lib, "winmm.lib")
#pragma comment(lib, "xinput.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "ole32.lib")

using namespace Gdiplus;

struct GameEntry {
    std::wstring title;
    std::wstring platform;
    std::wstring cover;
    std::wstring exe;
    std::wstring args;
    std::wstring workingDir;
    std::wstring processName;
    Image* coverImg = nullptr;
    Image* badgeImg = nullptr;
};

static const wchar_t* BASE_DIR   = L"C:\\ConsoleUI";
static const wchar_t* BADGES_DIR = L"C:\\ConsoleUI\\badges";
static const wchar_t* GAMES_JSON = L"C:\\ConsoleUI\\games.json";
static const wchar_t* LAUNCH_LOG = L"C:\\ConsoleUI\\launch.log";
static const bool KILL_EXPLORER  = false;

static const std::vector<std::wstring> TABS = {
    L"Your Collection", L"PS5", L"PS4", L"PS3", L"PS2", L"PS1", L"PC"
};

static HWND g_hWnd = nullptr;
static ULONG_PTR g_gdiplusToken = 0;

static std::vector<GameEntry> g_allGames;
static std::vector<int> g_filteredIndices;
static int g_currentTab = 0;
static int g_selectedIdx = 0;
static int g_headerFocus = 0; // 0 = Grid, 1 = Exit
static bool g_gameInSession = false;

static int g_colsPerRow = 5;
static int g_tileSize = 200;
static int g_gap = 12;
static int g_rowStepY = 212;
static float g_scrollY = 0.0f;
static bool g_hasTargetScroll = false;
static float g_targetScrollY = 0.0f;
static float g_maxScrollY = 0.0f;

static RECT g_hostRect = { 55, 130, 1865, 900 };
static RECT g_exitRect = { 1770, 28, 1858, 66 };
static std::vector<RECT> g_tabRects;
static std::wstring g_clockText = L"";
static std::wstring g_vcText = L"";

static ULONGLONG g_lastNavTick = 0;
static bool g_guideWasDown = false;

static void LogMsg(const std::wstring& msg) {
    CreateDirectoryW(BASE_DIR, nullptr);
    FILE* f = nullptr;
    if (_wfopen_s(&f, LAUNCH_LOG, L"a, ccs=UTF-8") == 0 && f) {
        SYSTEMTIME st;
        GetLocalTime(&st);
        fwprintf(f, L"%04d-%02d-%02d %02d:%02d:%02d  %s\n",
                 st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond, msg.c_str());
        fclose(f);
    }
}

static std::wstring Utf8ToWide(const std::string& s) {
    if (s.empty()) return L"";
    int len = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), (int)s.size(), nullptr, 0);
    if (len <= 0) return L"";
    std::wstring out(len, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.c_str(), (int)s.size(), &out[0], len);
    return out;
}

static std::wstring ToUpperTrim(std::wstring s) {
    while (!s.empty() && iswspace(s.front())) s.erase(s.begin());
    while (!s.empty() && iswspace(s.back())) s.pop_back();
    for (auto& ch : s) ch = (wchar_t)towupper(ch);
    return s;
}

static bool EqualsIgnoreCase(const std::wstring& a, const std::wstring& b) {
    return ToUpperTrim(a) == ToUpperTrim(b);
}

static Image* LoadImageNoLock(const std::wstring& path) {
    if (path.empty() || GetFileAttributesW(path.c_str()) == INVALID_FILE_ATTRIBUTES) return nullptr;
    FILE* f = nullptr;
    if (_wfopen_s(&f, path.c_str(), L"rb") != 0 || !f) return nullptr;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (sz <= 8) { fclose(f); return nullptr; }
    HGLOBAL hMem = GlobalAlloc(GMEM_MOVEABLE, sz);
    if (!hMem) { fclose(f); return nullptr; }
    void* pMem = GlobalLock(hMem);
    fread(pMem, 1, sz, f);
    GlobalUnlock(hMem);
    fclose(f);

    IStream* pStream = nullptr;
    if (FAILED(CreateStreamOnHGlobal(hMem, TRUE, &pStream)) || !pStream) {
        GlobalFree(hMem);
        return nullptr;
    }
    Image* img = Image::FromStream(pStream, TRUE);
    pStream->Release();
    if (!img || img->GetLastStatus() != Ok) {
        delete img;
        return nullptr;
    }
    return img;
}

static Image* GetBadgeForPlatform(const std::wstring& plat) {
    std::wstring u = ToUpperTrim(plat);
    if (u == L"PSONE" || u == L"PS ONE") u = L"PS1";
    const wchar_t* exts[] = { L".png", L".jpg", L".jpeg", L".bmp" };
    for (const wchar_t* ext : exts) {
        std::wstring p = std::wstring(BADGES_DIR) + L"\\" + u + ext;
        Image* img = LoadImageNoLock(p);
        if (img) return img;
    }
    return nullptr;
}

static void ParseGamesJson(const std::wstring& path) {
    g_allGames.clear();
    std::ifstream ifs(path, std::ios::binary);
    if (!ifs.is_open()) {
        GameEntry g;
        g.title = L"Add games to C:\\ConsoleUI\\games.json";
        g.platform = L"PS5";
        g_allGames.push_back(g);
        return;
    }
    std::ostringstream ss;
    ss << ifs.rdbuf();
    std::string raw = ss.str();

    auto extractField = [&](size_t start, size_t end, const char* key) -> std::wstring {
        std::string pat = std::string("\"") + key + "\"";
        size_t kPos = raw.find(pat, start);
        if (kPos == std::string::npos || kPos >= end) return L"";
        size_t colon = raw.find(':', kPos + pat.size());
        if (colon == std::string::npos || colon >= end) return L"";
        size_t q1 = raw.find('"', colon + 1);
        if (q1 == std::string::npos || q1 >= end) return L"";
        std::string val;
        for (size_t i = q1 + 1; i < end; ++i) {
            char c = raw[i];
            if (c == '\\' && i + 1 < end) {
                char nxt = raw[++i];
                if (nxt == '\\') val.push_back('\\');
                else if (nxt == '"') val.push_back('"');
                else if (nxt == 'n') val.push_back('\n');
                else val.push_back(nxt);
            } else if (c == '"') {
                break;
            } else {
                val.push_back(c);
            }
        }
        return Utf8ToWide(val);
    };

    size_t pos = 0;
    while (pos < raw.size()) {
        size_t objStart = raw.find('{', pos);
        if (objStart == std::string::npos) break;
        int depth = 0;
        bool inStr = false;
        size_t objEnd = std::string::npos;
        for (size_t i = objStart; i < raw.size(); ++i) {
            char c = raw[i];
            if (c == '"' && (i == 0 || raw[i - 1] != '\\')) inStr = !inStr;
            if (!inStr) {
                if (c == '{') depth++;
                else if (c == '}') {
                    depth--;
                    if (depth == 0) { objEnd = i; break; }
                }
            }
        }
        if (objEnd == std::string::npos) break;

        GameEntry g;
        g.title       = extractField(objStart, objEnd, "title");
        g.platform    = extractField(objStart, objEnd, "platform");
        g.cover       = extractField(objStart, objEnd, "cover");
        g.exe         = extractField(objStart, objEnd, "exe");
        g.args        = extractField(objStart, objEnd, "args");
        g.workingDir  = extractField(objStart, objEnd, "workingDir");
        g.processName = extractField(objStart, objEnd, "processName");
        if (!g.title.empty() || !g.exe.empty()) {
            g.coverImg = LoadImageNoLock(g.cover);
            g.badgeImg = GetBadgeForPlatform(g.platform);
            g_allGames.push_back(g);
        }
        pos = objEnd + 1;
    }

    if (g_allGames.empty()) {
        GameEntry g;
        g.title = L"No valid games found in games.json";
        g.platform = L"PS5";
        g_allGames.push_back(g);
    }
}

static void RebuildFilteredGames() {
    g_filteredIndices.clear();
    const std::wstring& activeTab = TABS[g_currentTab];
    for (int i = 0; i < (int)g_allGames.size(); ++i) {
        if (activeTab == L"Your Collection" || EqualsIgnoreCase(g_allGames[i].platform, activeTab)) {
            g_filteredIndices.push_back(i);
        }
    }
    g_selectedIdx = 0;
    g_headerFocus = 0;
    g_scrollY = 0.0f;
    g_hasTargetScroll = false;
}

static void RecalcLayout(int w, int h) {
    int marginX = (std::max)(24, (int)std::lround(w * 0.028));
    int topY    = (std::max)(18, (int)std::lround(h * 0.024));

    g_exitRect = { w - marginX - 88, topY + 2, w - marginX, topY + 40 };

    int tabY = topY + 56;
    g_tabRects.clear();
    int curX = marginX;
    for (size_t i = 0; i < TABS.size(); ++i) {
        int tabW = (int)(TABS[i].size() * 11) + 34;
        g_tabRects.push_back({ curX, tabY, curX + tabW, tabY + 36 });
        curX += tabW + 10;
    }

    int gridTop = tabY + 48;
    int gridBot = (std::max)(gridTop + 180, h - topY);
    g_hostRect = { marginX, gridTop, w - marginX, gridBot };

    int hostW = (std::max)(360, (int)(g_hostRect.right - g_hostRect.left));
    int hostH = (std::max)(180, (int)(g_hostRect.bottom - g_hostRect.top));

    if (hostW < 760) g_colsPerRow = 3;
    else if (hostW < 1150) g_colsPerRow = 4;
    else if (hostW > 2100) g_colsPerRow = 6;
    else g_colsPerRow = 5;

    g_gap = (std::max)(10, (int)std::lround(hostW * 0.008));
    g_tileSize = (std::max)(150, (hostW - g_gap * (g_colsPerRow - 1)) / g_colsPerRow);
    g_rowStepY = g_tileSize + g_gap;

    int total = (int)g_filteredIndices.size();
    int rows = (total > 0) ? ((total + g_colsPerRow - 1) / g_colsPerRow) : 0;
    int contentH = (rows > 0) ? (rows * g_tileSize + (rows - 1) * g_gap) : 0;
    g_maxScrollY = (float)(std::max)(0, contentH - hostH);
}

static void EnsureSelectedVisible() {
    if (g_headerFocus != 0 || g_filteredIndices.empty() || g_maxScrollY <= 0.0f) return;
    int row = g_selectedIdx / g_colsPerRow;
    float slotTop = (float)(row * g_rowStepY);
    float slotBot = slotTop + (float)g_tileSize;
    float viewTop = g_hasTargetScroll ? g_targetScrollY : g_scrollY;
    float viewH = (float)(g_hostRect.bottom - g_hostRect.top);
    float viewBot = viewTop + viewH;
    float pad = 16.0f;

    if (slotBot + pad > viewBot) {
        g_hasTargetScroll = true;
        g_targetScrollY = (std::max)(0.0f, (std::min)(g_maxScrollY, (slotBot + pad) - viewH));
    } else if (slotTop - pad < viewTop) {
        g_hasTargetScroll = true;
        g_targetScrollY = (std::max)(0.0f, (std::min)(g_maxScrollY, slotTop - pad));
    }
}

// Returns 0=None, 1=Left, 2=Right, 3=Up, 4=Down, 5=Confirm, 6=PrevTab, 7=NextTab
static int PollControllerAction(bool& guideDownOut) {
    JOYINFOEX joy{};
    joy.dwSize = sizeof(JOYINFOEX);
    joy.dwFlags = JOY_RETURNALL;
    if (joyGetPosEx(JOYSTICKID1, &joy) == JOYERR_NOERROR) {
        guideDownOut = ((joy.dwButtons & (1u << 12)) != 0);
        if (joy.dwPOV != JOY_POVCENTERED) {
            if (joy.dwPOV >= 31500 || joy.dwPOV <= 4500) return 3;
            if (joy.dwPOV > 4500 && joy.dwPOV < 13500) return 2;
            if (joy.dwPOV >= 13500 && joy.dwPOV <= 22500) return 4;
            if (joy.dwPOV > 22500 && joy.dwPOV < 31500) return 1;
        }
        if (joy.dwXpos < 14000) return 1;
        if (joy.dwXpos > 51500) return 2;
        if (joy.dwYpos < 14000) return 3;
        if (joy.dwYpos > 51500) return 4;
        if ((joy.dwButtons & 0x0002u) || (joy.dwButtons & 0x0001u)) return 5;
        if (joy.dwButtons & 0x0010u) return 6;
        if (joy.dwButtons & 0x0020u) return 7;
    } else {
        guideDownOut = false;
    }

    XINPUT_STATE xs{};
    if (XInputGetState(0, &xs) == ERROR_SUCCESS) {
        auto& p = xs.Gamepad;
        if ((p.wButtons & XINPUT_GAMEPAD_DPAD_LEFT) || p.sThumbLX < -16000) return 1;
        if ((p.wButtons & XINPUT_GAMEPAD_DPAD_RIGHT) || p.sThumbLX > 16000) return 2;
        if ((p.wButtons & XINPUT_GAMEPAD_DPAD_UP) || p.sThumbLY > 16000) return 3;
        if ((p.wButtons & XINPUT_GAMEPAD_DPAD_DOWN) || p.sThumbLY < -16000) return 4;
        if (p.wButtons & XINPUT_GAMEPAD_A) return 5;
        if (p.wButtons & XINPUT_GAMEPAD_LEFT_SHOULDER) return 6;
        if (p.wButtons & XINPUT_GAMEPAD_RIGHT_SHOULDER) return 7;
    }
    return 0;
}

struct PauseMenuState {
    const std::wstring& title;
    int menuIdx = 0;
};

static bool ShowPauseMenu(const std::wstring& gameTitle) {
    PauseMenuState state{ gameTitle, 0 };
    int choice = -1;

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = [](HWND h, UINT m, WPARAM wp, LPARAM lp) -> LRESULT {
        if (m == WM_NCCREATE) {
            auto cs = reinterpret_cast<CREATESTRUCTW*>(lp);
            SetWindowLongPtrW(h, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
            return DefWindowProcW(h, m, wp, lp);
        }
        auto* st = reinterpret_cast<PauseMenuState*>(GetWindowLongPtrW(h, GWLP_USERDATA));
        if (m == WM_KEYDOWN && st) {
            if (wp == VK_UP) st->menuIdx = 0;
            else if (wp == VK_DOWN) st->menuIdx = 1;
            else if (wp == VK_RETURN) SetPropW(h, L"Choice", (HANDLE)(INT_PTR)(st->menuIdx));
            else if (wp == VK_ESCAPE) SetPropW(h, L"Choice", (HANDLE)(INT_PTR)0);
            InvalidateRect(h, nullptr, FALSE);
            return 0;
        }
        if (m == WM_PAINT && st) {
            PAINTSTRUCT ps;
            HDC hdc = BeginPaint(h, &ps);
            RECT rc; GetClientRect(h, &rc);
            HBRUSH bg = CreateSolidBrush(RGB(20, 24, 38));
            FillRect(hdc, &rc, bg);
            DeleteObject(bg);

            SetBkMode(hdc, TRANSPARENT);
            SetTextColor(hdc, RGB(255, 255, 255));
            RECT tr = { 28, 22, rc.right - 28, 60 };
            DrawTextW(hdc, st->title.c_str(), -1, &tr, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);

            const wchar_t* opts[2] = { L"Resume Game", L"Exit Game" };
            for (int i = 0; i < 2; ++i) {
                RECT r = { 28, 82 + i * 64, rc.right - 28, 138 + i * 64 };
                bool sel = (st->menuIdx == i);
                HBRUSH ib = CreateSolidBrush(sel ? RGB(255, 255, 255) : RGB(32, 40, 64));
                FillRect(hdc, &r, ib);
                DeleteObject(ib);
                SetTextColor(hdc, sel ? RGB(10, 12, 18) : RGB(205, 215, 235));
                RECT trOpt = { r.left + 18, r.top, r.right - 12, r.bottom };
                DrawTextW(hdc, opts[i], -1, &trOpt, DT_LEFT | DT_VCENTER | DT_SINGLELINE);
            }
            EndPaint(h, &ps);
            return 0;
        }
        return DefWindowProcW(h, m, wp, lp);
    };
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"ConsoleUIPauseMenu";
    RegisterClassExW(&wc);

    int sw = GetSystemMetrics(SM_CXSCREEN);
    int sh = GetSystemMetrics(SM_CYSCREEN);
    HWND hMenu = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, L"ConsoleUIPauseMenu", L"",
                               WS_POPUP | WS_VISIBLE, (sw - 480) / 2, (sh - 240) / 2, 480, 240,
                               nullptr, nullptr, wc.hInstance, &state);
    SetForegroundWindow(hMenu);

    ULONGLONG lastInput = GetTickCount64();
    while (IsWindow(hMenu)) {
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        HANDLE prop = GetPropW(hMenu, L"Choice");
        if (prop) {
            choice = (int)(INT_PTR)prop;
            break;
        }
        if (GetTickCount64() - lastInput > 190) {
            bool gDown = false;
            int act = PollControllerAction(gDown);
            if (act == 3) { state.menuIdx = 0; lastInput = GetTickCount64(); InvalidateRect(hMenu, nullptr, FALSE); }
            else if (act == 4) { state.menuIdx = 1; lastInput = GetTickCount64(); InvalidateRect(hMenu, nullptr, FALSE); }
            else if (act == 5) { choice = state.menuIdx; break; }
        }
        Sleep(25);
    }
    if (IsWindow(hMenu)) DestroyWindow(hMenu);
    return (choice == 1);
}

static void LaunchSelectedGame() {
    if (g_filteredIndices.empty()) return;
    const GameEntry& g = g_allGames[g_filteredIndices[g_selectedIdx]];
    if (g.exe.empty()) return;

    LogMsg(L"LAUNCH '" + g.title + L"' exe=" + g.exe + L" args=" + g.args);

    g_gameInSession = true;
    ShowWindow(g_hWnd, SW_HIDE);

    SHELLEXECUTEINFOW sei{};
    sei.cbSize = sizeof(sei);
    sei.fMask = SEE_MASK_NOCLOSEPROCESS;
    sei.lpFile = g.exe.c_str();
    sei.lpParameters = g.args.empty() ? nullptr : g.args.c_str();
    sei.lpDirectory = g.workingDir.empty() ? nullptr : g.workingDir.c_str();
    sei.nShow = SW_SHOWNORMAL;

    if (ShellExecuteExW(&sei) && sei.hProcess) {
        ULONGLONG lastCtrl = GetTickCount64();
        while (WaitForSingleObject(sei.hProcess, 50) == WAIT_TIMEOUT) {
            if (GetTickCount64() - lastCtrl > 190) {
                bool gDown = false;
                PollControllerAction(gDown);
                if (gDown && !g_guideWasDown) {
                    lastCtrl = GetTickCount64();
                    bool exitGame = ShowPauseMenu(g.title);
                    if (exitGame) {
                        TerminateProcess(sei.hProcess, 0);
                        break;
                    }
                }
                g_guideWasDown = gDown;
            }
        }
        CloseHandle(sei.hProcess);
    }

    g_gameInSession = false;
    ShowWindow(g_hWnd, SW_SHOW);
    SetForegroundWindow(g_hWnd);
    InvalidateRect(g_hWnd, nullptr, FALSE);
}

static void ApplyAction(int act) {
    if (g_gameInSession) return;
    int total = (int)g_filteredIndices.size();
    switch (act) {
        case 6:
            g_currentTab = (g_currentTab - 1 + (int)TABS.size()) % (int)TABS.size();
            RebuildFilteredGames();
            break;
        case 7:
            g_currentTab = (g_currentTab + 1) % (int)TABS.size();
            RebuildFilteredGames();
            break;
        case 1:
            if (g_headerFocus == 1) g_headerFocus = 0;
            else if (total > 0) g_selectedIdx = (g_selectedIdx - 1 + total) % total;
            EnsureSelectedVisible();
            break;
        case 2:
            if (total > 0) g_selectedIdx = (g_selectedIdx + 1) % total;
            EnsureSelectedVisible();
            break;
        case 4:
            if (g_headerFocus != 0) {
                g_headerFocus = 0;
            } else if (total > 0) {
                int currRow = g_selectedIdx / g_colsPerRow;
                int lastRow = (total - 1) / g_colsPerRow;
                if (currRow < lastRow) {
                    int next = g_selectedIdx + g_colsPerRow;
                    if (next >= total) next = total - 1;
                    g_selectedIdx = next;
                }
            }
            EnsureSelectedVisible();
            break;
        case 3:
            if (g_headerFocus == 0) {
                if (total == 0 || g_selectedIdx < g_colsPerRow) {
                    g_headerFocus = 1;
                } else {
                    g_selectedIdx -= g_colsPerRow;
                }
            }
            EnsureSelectedVisible();
            break;
        case 5:
            if (g_headerFocus == 1) PostMessageW(g_hWnd, WM_CLOSE, 0, 0);
            else LaunchSelectedGame();
            return;
    }
    InvalidateRect(g_hWnd, nullptr, FALSE);
}

static void RenderFrame(HDC hdc, int w, int h) {
    HDC memDc = CreateCompatibleDC(hdc);
    HBITMAP memBmp = CreateCompatibleBitmap(hdc, w, h);
    HGDIOBJ oldBmp = SelectObject(memDc, memBmp);

    HBRUSH bgBrush = CreateSolidBrush(RGB(8, 10, 18));
    RECT fullRc = { 0, 0, w, h };
    FillRect(memDc, &fullRc, bgBrush);
    DeleteObject(bgBrush);

    SetBkMode(memDc, TRANSPARENT);
    HFONT titleFont = CreateFontW(-34, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                                  OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    HFONT uiFont = CreateFontW(-18, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                               OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
    HFONT tileFont = CreateFontW(-20, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                                 OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");

    int marginX = (std::max)(24, (int)std::lround(w * 0.028));
    int topY    = (std::max)(18, (int)std::lround(h * 0.024));

    SelectObject(memDc, titleFont);
    SetTextColor(memDc, RGB(255, 255, 255));
    RECT hdrRc = { marginX, topY, marginX + 360, topY + 46 };
    DrawTextW(memDc, L"Game Library", -1, &hdrRc, DT_LEFT | DT_VCENTER | DT_SINGLELINE);

    if (!g_vcText.empty()) {
        HBRUSH vcBrush = CreateSolidBrush(RGB(18, 28, 36));
        RECT vcRc = { marginX + 260, topY + 6, g_exitRect.left - 180, topY + 40 };
        FillRect(memDc, &vcRc, vcBrush);
        DeleteObject(vcBrush);
        SelectObject(memDc, uiFont);
        SetTextColor(memDc, RGB(135, 225, 165));
        RECT vcTxtRc = { vcRc.left + 12, vcRc.top, vcRc.right - 12, vcRc.bottom };
        DrawTextW(memDc, g_vcText.c_str(), -1, &vcTxtRc, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
    }

    SelectObject(memDc, uiFont);
    SetTextColor(memDc, RGB(215, 220, 235));
    RECT clkRc = { g_exitRect.left - 140, g_exitRect.top, g_exitRect.left - 18, g_exitRect.bottom };
    DrawTextW(memDc, g_clockText.c_str(), -1, &clkRc, DT_RIGHT | DT_VCENTER | DT_SINGLELINE);

    bool exitSel = (g_headerFocus == 1);
    HBRUSH exitBg = CreateSolidBrush(exitSel ? RGB(255, 255, 255) : RGB(24, 28, 44));
    FillRect(memDc, &g_exitRect, exitBg);
    DeleteObject(exitBg);
    HPEN exitPen = CreatePen(PS_SOLID, exitSel ? 2 : 1, exitSel ? RGB(255, 255, 255) : RGB(70, 82, 115));
    HGDIOBJ oldPen = SelectObject(memDc, exitPen);
    HGDIOBJ oldBr = SelectObject(memDc, GetStockObject(NULL_BRUSH));
    Rectangle(memDc, g_exitRect.left, g_exitRect.top, g_exitRect.right, g_exitRect.bottom);
    SelectObject(memDc, oldPen);
    SelectObject(memDc, oldBr);
    DeleteObject(exitPen);
    SetTextColor(memDc, exitSel ? RGB(10, 12, 18) : RGB(205, 215, 235));
    DrawTextW(memDc, L"Exit", -1, &g_exitRect, DT_CENTER | DT_VCENTER | DT_SINGLELINE);

    for (size_t i = 0; i < TABS.size(); ++i) {
        bool active = ((int)i == g_currentTab);
        if (active) {
            HBRUSH tb = CreateSolidBrush(RGB(32, 40, 64));
            FillRect(memDc, &g_tabRects[i], tb);
            DeleteObject(tb);
            SetTextColor(memDc, RGB(255, 255, 255));
        } else {
            SetTextColor(memDc, RGB(140, 150, 175));
        }
        DrawTextW(memDc, TABS[i].c_str(), -1, &g_tabRects[i], DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }

    HRGN clipRgn = CreateRectRgnIndirect(&g_hostRect);
    SelectClipRgn(memDc, clipRgn);

    int hostW = (int)(g_hostRect.right - g_hostRect.left);
    int panelW = g_tileSize * g_colsPerRow + g_gap * (g_colsPerRow - 1);
    int panelX = g_hostRect.left + (std::max)(0, (hostW - panelW) / 2);
    int scrollInt = (int)std::lround(g_scrollY);

    Graphics gfx(memDc);
    gfx.SetInterpolationMode(InterpolationModeHighQualityBicubic);

    int total = (int)g_filteredIndices.size();
    for (int i = 0; i < total; ++i) {
        int row = i / g_colsPerRow;
        int col = i % g_colsPerRow;
        int x = panelX + col * (g_tileSize + g_gap);
        int y = g_hostRect.top + row * g_rowStepY - scrollInt;

        if (y + g_tileSize < g_hostRect.top || y > g_hostRect.bottom) continue;

        bool isSel = (g_headerFocus == 0 && i == g_selectedIdx);
        if (isSel) {
            HBRUSH ringB = CreateSolidBrush(RGB(255, 255, 255));
            RECT ringRc = { x, y, x + g_tileSize, y + g_tileSize };
            FillRect(memDc, &ringRc, ringB);
            DeleteObject(ringB);
        }

        int ringPad = 4;
        int artX = x + ringPad;
        int artY = y + ringPad;
        int artS = g_tileSize - ringPad * 2;

        HBRUSH slotB = CreateSolidBrush(RGB(14, 17, 28));
        RECT artRc = { artX, artY, artX + artS, artY + artS };
        FillRect(memDc, &artRc, slotB);
        DeleteObject(slotB);

        const GameEntry& g = g_allGames[g_filteredIndices[i]];
        if (g.coverImg) {
            gfx.DrawImage(g.coverImg, artX, artY, artS, artS);
        } else {
            SelectObject(memDc, tileFont);
            SetTextColor(memDc, RGB(255, 255, 255));
            DrawTextW(memDc, g.title.c_str(), -1, &artRc, DT_CENTER | DT_VCENTER | DT_WORDBREAK);
        }

        if (isSel) {
            int barH = g.badgeImg ? 78 : 44;
            int barY = artY + artS - barH;
            HBRUSH barB = CreateSolidBrush(RGB(15, 18, 28));
            RECT barRc = { artX, barY, artX + artS, artY + artS };
            FillRect(memDc, &barRc, barB);
            DeleteObject(barB);

            if (g.badgeImg) {
                int bw = (std::max)(64, (std::min)(104, (int)std::lround(artS * 0.28)));
                int bh = (std::max)(24, (int)std::lround(bw * 0.36));
                gfx.DrawImage(g.badgeImg, artX + 8, barY + 8, bw, bh);
            }

            SelectObject(memDc, tileFont);
            SetTextColor(memDc, RGB(255, 255, 255));
            RECT lblRc = { artX + 8, artY + artS - 34, artX + artS - 8, artY + artS - 4 };
            DrawTextW(memDc, g.title.c_str(), -1, &lblRc, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
        }
    }

    SelectClipRgn(memDc, nullptr);
    DeleteObject(clipRgn);

    DeleteObject(titleFont);
    DeleteObject(uiFont);
    DeleteObject(tileFont);

    BitBlt(hdc, 0, 0, w, h, memDc, 0, 0, SRCCOPY);
    SelectObject(memDc, oldBmp);
    DeleteObject(memBmp);
    DeleteDC(memDc);
}

static void UpdateClock() {
    SYSTEMTIME st;
    GetLocalTime(&st);
    int hour12 = st.wHour % 12;
    if (hour12 == 0) hour12 = 12;
    const wchar_t* ampm = (st.wHour >= 12) ? L"PM" : L"AM";
    wchar_t buf[32];
    swprintf_s(buf, L"%d:%02d %s", hour12, st.wMinute, ampm);
    g_clockText = buf;
}

static LRESULT CALLBACK WndProc(HWND hWnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_CREATE: {
            SetTimer(hWnd, 1, 16, nullptr);
            SetTimer(hWnd, 2, 1000, nullptr);
            UpdateClock();
            RECT rc; GetClientRect(hWnd, &rc);
            RecalcLayout(rc.right, rc.bottom);
            return 0;
        }
        case WM_SIZE: {
            RecalcLayout(LOWORD(lParam), HIWORD(lParam));
            InvalidateRect(hWnd, nullptr, FALSE);
            return 0;
        }
        case WM_TIMER: {
            if (wParam == 1 && !g_gameInSession) {
                bool changed = false;
                if (g_hasTargetScroll) {
                    float diff = g_targetScrollY - g_scrollY;
                    if (std::fabs(diff) <= 1.5f) {
                        g_scrollY = g_targetScrollY;
                        g_hasTargetScroll = false;
                    } else {
                        g_scrollY += diff * 0.45f;
                    }
                    changed = true;
                }
                if (GetForegroundWindow() == hWnd && (GetTickCount64() - g_lastNavTick > 190)) {
                    bool gDown = false;
                    int act = PollControllerAction(gDown);
                    if (act != 0) {
                        g_lastNavTick = GetTickCount64();
                        ApplyAction(act);
                        changed = false;
                    }
                }
                if (changed) InvalidateRect(hWnd, nullptr, FALSE);
            } else if (wParam == 2) {
                std::wstring prev = g_clockText;
                UpdateClock();
                if (prev != g_clockText) InvalidateRect(hWnd, nullptr, FALSE);
            }
            return 0;
        }
        case WM_MOUSEWHEEL: {
            if (g_gameInSession || g_maxScrollY <= 0.0f) return 0;
            int delta = GET_WHEEL_DELTA_WPARAM(wParam);
            float base = g_hasTargetScroll ? g_targetScrollY : g_scrollY;
            float rows = -(delta / 120.0f);
            g_hasTargetScroll = true;
            g_targetScrollY = (std::max)(0.0f, (std::min)(g_maxScrollY, base + rows * (float)g_rowStepY));
            InvalidateRect(hWnd, nullptr, FALSE);
            return 0;
        }
        case WM_KEYDOWN: {
            if (wParam == 'Q') ApplyAction(6);
            else if (wParam == 'E') ApplyAction(7);
            else if (wParam == VK_LEFT) ApplyAction(1);
            else if (wParam == VK_RIGHT) ApplyAction(2);
            else if (wParam == VK_UP) ApplyAction(3);
            else if (wParam == VK_DOWN) ApplyAction(4);
            else if (wParam == VK_RETURN) ApplyAction(5);
            return 0;
        }
        case WM_LBUTTONDOWN: {
            int mx = (short)LOWORD(lParam);
            int my = (short)HIWORD(lParam);
            POINT pt = { mx, my };
            if (PtInRect(&g_exitRect, pt)) {
                PostMessageW(hWnd, WM_CLOSE, 0, 0);
                return 0;
            }
            for (size_t i = 0; i < g_tabRects.size(); ++i) {
                if (PtInRect(&g_tabRects[i], pt)) {
                    g_currentTab = (int)i;
                    RebuildFilteredGames();
                    RECT rc; GetClientRect(hWnd, &rc);
                    RecalcLayout(rc.right, rc.bottom);
                    InvalidateRect(hWnd, nullptr, FALSE);
                    return 0;
                }
            }
            if (PtInRect(&g_hostRect, pt)) {
                int hostW = (int)(g_hostRect.right - g_hostRect.left);
                int panelW = g_tileSize * g_colsPerRow + g_gap * (g_colsPerRow - 1);
                int panelX = g_hostRect.left + (std::max)(0, (hostW - panelW) / 2);
                int col = (mx - panelX) / (g_tileSize + g_gap);
                int row = (my - g_hostRect.top + (int)std::lround(g_scrollY)) / g_rowStepY;
                if (col >= 0 && col < g_colsPerRow && row >= 0) {
                    int idx = row * g_colsPerRow + col;
                    if (idx >= 0 && idx < (int)g_filteredIndices.size()) {
                        g_headerFocus = 0;
                        g_selectedIdx = idx;
                        EnsureSelectedVisible();
                        InvalidateRect(hWnd, nullptr, FALSE);
                    }
                }
            }
            return 0;
        }
        case WM_LBUTTONDBLCLK: {
            int mx = (short)LOWORD(lParam);
            int my = (short)HIWORD(lParam);
            POINT pt = { mx, my };
            if (PtInRect(&g_hostRect, pt)) {
                LaunchSelectedGame();
            }
            return 0;
        }
        case WM_PAINT: {
            PAINTSTRUCT ps;
            HDC hdc = BeginPaint(hWnd, &ps);
            RECT rc; GetClientRect(hWnd, &rc);
            RenderFrame(hdc, rc.right, rc.bottom);
            EndPaint(hWnd, &ps);
            return 0;
        }
        case WM_ERASEBKGND:
            return 1;
        case WM_DESTROY: {
            KillTimer(hWnd, 1);
            KillTimer(hWnd, 2);
            for (auto& g : g_allGames) {
                delete g.coverImg;
                delete g.badgeImg;
            }
            PostQuitMessage(0);
            return 0;
        }
    }
    return DefWindowProcW(hWnd, msg, wParam, lParam);
}

int WINAPI wWinMain(HINSTANCE hInst, HINSTANCE, PWSTR, int) {
    GdiplusStartupInput gdipInput;
    GdiplusStartup(&g_gdiplusToken, &gdipInput, nullptr);

    if (KILL_EXPLORER) {
        system("taskkill /F /IM explorer.exe >nul 2>&1");
    }

    ParseGamesJson(GAMES_JSON);
    RebuildFilteredGames();

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS;
    wc.lpfnWndProc = WndProc;
    wc.hInstance = hInst;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = L"ConsoleUINativeWindow";
    RegisterClassExW(&wc);

    int sw = GetSystemMetrics(SM_CXSCREEN);
    int sh = GetSystemMetrics(SM_CYSCREEN);
    g_hWnd = CreateWindowExW(WS_EX_TOPMOST, L"ConsoleUINativeWindow", L"PS5 Game Library",
                           WS_POPUP | WS_VISIBLE, 0, 0, sw, sh,
                           nullptr, nullptr, hInst, nullptr);

    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    if (KILL_EXPLORER) {
        ShellExecuteW(nullptr, L"open", L"explorer.exe", nullptr, nullptr, SW_SHOWNORMAL);
    }

    GdiplusShutdown(g_gdiplusToken);
    return 0;
}