#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <windowsx.h>
#include <bcrypt.h>
#include <mfapi.h>
#include <shellapi.h>
#include <winhttp.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#include "gpu_renderer.h"
#include "hud_overlay.h"
#include "image_cache.h"
#include "ipc_server.h"
#include "json_mini.h"
#include "layouts.h"
#include "model.h"
#include "video_player.h"
#include "we_recorder.h"

namespace {

double steadyNowSec() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

std::string generateHexToken(size_t bytes = 16) {
    std::vector<uint8_t> raw(bytes, 0);
    if (BCryptGenRandom(nullptr, raw.data(), static_cast<ULONG>(raw.size()), BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) {
        auto t = static_cast<uint64_t>(std::chrono::high_resolution_clock::now().time_since_epoch().count());
        uint64_t pid = static_cast<uint64_t>(::GetCurrentProcessId());
        for (size_t i = 0; i < bytes; ++i) {
            t = t * 6364136223846793005ULL + 1442695040888963407ULL + pid;
            raw[i] = static_cast<uint8_t>((t >> 32) & 0xFF);
        }
    }
    static const char kHex[] = "0123456789abcdef";
    std::string out;
    out.reserve(bytes * 2);
    for (uint8_t b : raw) {
        out.push_back(kHex[(b >> 4) & 0xF]);
        out.push_back(kHex[b & 0xF]);
    }
    return out;
}

std::string defaultNetCacheDir() {
    wchar_t buf[MAX_PATH]{};
    DWORD n = ::GetEnvironmentVariableW(L"LOCALAPPDATA", buf, MAX_PATH);
    std::wstring base = (n > 0 && n < MAX_PATH) ? std::wstring(buf, n) : L".";
    std::wstring dir = base + L"\\YASB\\data\\Wallpapers\\native_net_cache";
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    return wideToUtf8(dir);
}

bool writeTextFileAtomic(const std::string& path, const std::string& content) {
    if (path.empty()) return false;
    std::wstring wp = utf8ToWide(path);
    std::wstring tmp = wp + L"." + std::to_wstring(::GetCurrentProcessId()) + L".tmp";
    {
        std::ofstream ofs(std::filesystem::path(tmp), std::ios::binary | std::ios::trunc);
        if (!ofs) return false;
        ofs.write(content.data(), static_cast<std::streamsize>(content.size()));
        if (!ofs.good()) return false;
    }
    if (!::MoveFileExW(tmp.c_str(), wp.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        ::DeleteFileW(tmp.c_str());
        return false;
    }
    return true;
}

std::vector<std::string> splitPipe(const std::string& s) {
    std::vector<std::string> out;
    size_t pos = 0;
    while (pos <= s.size()) {
        size_t bar = s.find('|', pos);
        std::string part = (bar == std::string::npos) ? s.substr(pos) : s.substr(pos, bar - pos);
        while (!part.empty() && (part.front() == ' ' || part.front() == '\t')) part.erase(part.begin());
        while (!part.empty() && (part.back() == ' ' || part.back() == '\t')) part.pop_back();
        if (!part.empty()) out.push_back(std::move(part));
        if (bar == std::string::npos) break;
        pos = bar + 1;
    }
    return out;
}

class PickerApp {
public:
    bool init(uint16_t port, const std::string& token, const std::string& portFile, DWORD parentPid, const std::string& cacheDir) {
        parentPid_ = parentPid;
        portFile_ = portFile;
        if (parentPid_ != 0) {
            parentHandle_ = ::OpenProcess(SYNCHRONIZE, FALSE, parentPid_);
        }

        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(wc);
        wc.lpfnWndProc = &PickerApp::wndProcStatic;
        wc.hInstance = ::GetModuleHandleW(nullptr);
        wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
        wc.lpszClassName = L"MatterNativePickerWindow";
        if (!::RegisterClassExW(&wc) && ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
            return false;
        }

        // Hidden DirectComposition host window with zero redirection bitmap (true per-pixel alpha, zero blur)
        hwnd_ = ::CreateWindowExW(
            WS_EX_TOOLWINDOW | WS_EX_NOREDIRECTIONBITMAP | WS_EX_TOPMOST,
            wc.lpszClassName,
            L"MatterNativePicker",
            WS_POPUP,
            0, 32, 1920, 1048,
            nullptr, nullptr, wc.hInstance, this);
        if (!hwnd_) return false;

        if (!renderer_.init(hwnd_, 1920, 1048, 1.0f)) {
            return false;
        }
        if (!videoPool_.init(renderer_.d3dDevice(), renderer_.d3dContext(), renderer_.hwVideoSupported())) {
            return false;
        }
        if (!imageCache_.init(renderer_.d3dDevice(), cacheDir.empty() ? defaultNetCacheDir() : cacheDir)) {
            return false;
        }
        if (!hud_.init(renderer_.d2dContext(), renderer_.dwriteFactory(), snap_.fontFamily)) {
            return false;
        }

        if (!ipc_.start(hwnd_, port, token)) {
            return false;
        }
        ipc_.setStatus(false, renderer_.hwVideoSupported());

        json::Value ready = json::Value::makeObject();
        ready.o["ok"] = json::Value::makeBool(true);
        ready.o["port"] = json::Value::makeNumber(static_cast<double>(ipc_.port()));
        ready.o["token"] = json::Value::makeString(ipc_.token());
        ready.o["pid"] = json::Value::makeNumber(static_cast<double>(::GetCurrentProcessId()));
        ready.o["hwVideo"] = json::Value::makeBool(renderer_.hwVideoSupported());
        std::string readyStr = json::stringify(ready);
        if (!portFile_.empty()) {
            writeTextFileAtomic(portFile_, readyStr);
        }
        std::fwrite(readyStr.data(), 1, readyStr.size(), stdout);
        std::fputc('\n', stdout);
        std::fflush(stdout);
        return true;
    }

    int run() {
        double lastFrameSec = steadyNowSec();
        double lastHousekeepSec = lastFrameSec;
        bool running = true;

        while (running) {
            MSG msg{};
            while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                if (msg.message == WM_QUIT) {
                    running = false;
                    break;
                }
                ::TranslateMessage(&msg);
                ::DispatchMessageW(&msg);
            }
            if (!running) break;

            processIpcCommands(running);
            if (!running) break;

            double now = steadyNowSec();
            if (now - lastHousekeepSec >= 0.6) {
                lastHousekeepSec = now;
                videoPool_.evictExpired(now);
                if (parentHandle_ && ::WaitForSingleObject(parentHandle_, 0) == WAIT_OBJECT_0) {
                    running = false;
                    break;
                }
            }

            if (visible_ || closing_) {
                float dt = static_cast<float>(clampf(static_cast<float>(now - lastFrameSec), 0.001f, 0.05f));
                lastFrameSec = now;

                double tRender0 = steadyNowSec();
                bool animating = tickAndRender(now, dt);
                double renderMs = (steadyNowSec() - tRender0) * 1000.0;
                if (animating) {
                    ewmaFrameMs_ = ewmaFrameMs_ * 0.85 + renderMs * 0.15;
                }
                if (!animating && (visible_ && !closing_)) {
                    // Idle while open on static/waiting settle: wake promptly on input, IPC, or pre-warm wave
                    DWORD waitMs = videoPool_.hasPendingStagger() ? 18u : 40u;
                    ::MsgWaitForMultipleObjects(0, nullptr, FALSE, waitMs, QS_ALLINPUT);
                }
            } else {
                lastFrameSec = now;
                // Completely hidden: 0% CPU/GPU wait until IPC command or watchdog tick
                ::MsgWaitForMultipleObjects(0, nullptr, FALSE, 500, QS_ALLINPUT);
            }
        }

        shutdown();
        return 0;
    }

    void showDemoSnapshot(const std::string& folderDir) {
        PickerSnapshot demo;
        demo.screenX = 0;
        demo.screenY = 32;
        int sw = ::GetSystemMetrics(SM_CXSCREEN);
        int sh = ::GetSystemMetrics(SM_CYSCREEN);
        demo.screenW = std::max(800, sw);
        demo.screenH = std::max(500, sh - 32);
        demo.dpr = 1.0f;
        demo.viewMode = "slices";
        demo.desktopSources = {"gallery", "we"};
        demo.layoutPresets.clear();

        std::error_code ec;
        int idx = 0;
        for (const auto& entry : std::filesystem::directory_iterator(std::filesystem::path(utf8ToWide(folderDir)), ec)) {
            if (!entry.is_regular_file()) continue;
            auto ext = entry.path().extension().string();
            for (char& c : ext) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
            bool isImg = (ext == ".jpg" || ext == ".jpeg" || ext == ".png" || ext == ".webp" || ext == ".bmp");
            bool isVid = (ext == ".mp4" || ext == ".mkv" || ext == ".webm" || ext == ".mov");
            if (!isImg && !isVid) continue;
            PickerItem it;
            it.kind = isVid ? "we" : "static";
            it.id = wideToUtf8(entry.path().wstring());
            it.norm = it.id;
            it.title = wideToUtf8(entry.path().stem().wstring());
            it.badge = isVid ? "VIDEO" : "STATIC";
            it.weType = isVid ? "video" : "";
            it.isLive = isVid;
            if (isImg) {
                it.fastThumbPath = it.id;
                it.hdPreviewPath = it.id;
            } else {
                it.videoPath = it.id;
            }
            it.openDir = folderDir;
            demo.items.push_back(std::move(it));
            if (++idx >= 40) break;
        }
        snap_ = std::move(demo);
        demoExitOnDismiss_ = true;
        presentWindow();
    }

private:
    static LRESULT CALLBACK wndProcStatic(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
        PickerApp* app = nullptr;
        if (msg == WM_NCCREATE) {
            auto* cs = reinterpret_cast<CREATESTRUCTW*>(lParam);
            app = static_cast<PickerApp*>(cs->lpCreateParams);
            ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(app));
        } else {
            app = reinterpret_cast<PickerApp*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
        }
        if (app) return app->wndProc(hwnd, msg, wParam, lParam);
        return ::DefWindowProcW(hwnd, msg, wParam, lParam);
    }

    LRESULT wndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
        switch (msg) {
        case WM_APP_IPC_CMD:
            return 0;

        case WM_ACTIVATE:
            if (LOWORD(wParam) == WA_INACTIVE) {
                if (visible_ && !closing_ && (steadyNowSec() - openedAtSec_) > 0.36) {
                    beginDismiss(false);
                }
            }
            return 0;

        case WM_MOUSEMOVE: {
            if (!mouseTracking_) {
                TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
                ::TrackMouseEvent(&tme);
                mouseTracking_ = true;
            }
            float mx = static_cast<float>(GET_X_LPARAM(lParam)) / snap_.dpr;
            float my = static_cast<float>(GET_Y_LPARAM(lParam)) / snap_.dpr;
            HudAction dragAct = hud_.onPointerMove(mx, my);
            if (dragAct.type == HudAction::Type::SetSliceSkew) {
                int clamped = std::clamp(dragAct.intVal, 8, 60);
                if (snap_.sliceSkew != clamped) {
                    snap_.sliceSkew = clamped;
                    sliderDirtySkew_ = true;
                }
            } else if (dragAct.type == HudAction::Type::SetHexRadius) {
                int clamped = std::clamp(dragAct.intVal, 74, 155);
                if (snap_.hexRadius != clamped) {
                    snap_.hexRadius = clamped;
                    sliderDirtyHex_ = true;
                }
            } else if (!hud_.isContextMenuOpen() && !hud_.isDrawerOpen()) {
                int prevHov = layout_.hoveredIndex();
                layout_.onPointerMove(snap_, mx, my, static_cast<float>(snap_.screenW), static_cast<float>(snap_.screenH));
                if (layout_.hoveredIndex() != prevHov && layout_.hoveredIndex() >= 0) {
                    lastHoverChangeSec_ = steadyNowSec();
                }
            }
            dirty_ = true;
            return 0;
        }

        case WM_MOUSELEAVE:
            mouseTracking_ = false;
            hud_.onPointerMove(-1000.0f, -1000.0f);
            layout_.onPointerLeave();
            dirty_ = true;
            return 0;

        case WM_LBUTTONDOWN:
        case WM_RBUTTONDOWN: {
            bool rightBtn = (msg == WM_RBUTTONDOWN);
            float mx = static_cast<float>(GET_X_LPARAM(lParam)) / snap_.dpr;
            float my = static_cast<float>(GET_Y_LPARAM(lParam)) / snap_.dpr;
            handleMouseDown(mx, my, rightBtn);
            if (!rightBtn && hud_.isDraggingSlider()) {
                ::SetCapture(hwnd);
            }
            dirty_ = true;
            return 0;
        }

        case WM_LBUTTONUP:
            if (::GetCapture() == hwnd) {
                ::ReleaseCapture();
            }
            hud_.onMouseUp();
            if (sliderDirtySkew_) {
                sliderDirtySkew_ = false;
                json::Value ev = json::Value::makeObject();
                ev.o["type"] = json::Value::makeString("setSliceSkew");
                ev.o["sliceSkew"] = json::Value::makeNumber(static_cast<double>(snap_.sliceSkew));
                ipc_.pushEvent(std::move(ev));
            }
            if (sliderDirtyHex_) {
                sliderDirtyHex_ = false;
                json::Value ev = json::Value::makeObject();
                ev.o["type"] = json::Value::makeString("setHexRadius");
                ev.o["hexRadius"] = json::Value::makeNumber(static_cast<double>(snap_.hexRadius));
                ipc_.pushEvent(std::move(ev));
            }
            dirty_ = true;
            return 0;

        case WM_MOUSEWHEEL:
        case WM_MOUSEHWHEEL: {
            POINT pt{GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
            ::ScreenToClient(hwnd, &pt);
            float mx = static_cast<float>(pt.x) / snap_.dpr;
            float my = static_cast<float>(pt.y) / snap_.dpr;
            float rawDelta = static_cast<float>(GET_WHEEL_DELTA_WPARAM(wParam));
            // For WM_MOUSEHWHEEL, positive delta is right (+1), opposite of vertical wheel-up (-1)
            float delta = (msg == WM_MOUSEHWHEEL) ? -rawDelta : rawDelta;
            if (msg == WM_MOUSEWHEEL && hud_.onMouseWheel(mx, my, rawDelta, static_cast<float>(snap_.screenW), static_cast<float>(snap_.screenH))) {
                dirty_ = true;
                return 0;
            }
            if (hud_.isContextMenuOpen()) {
                hud_.closeContextMenu();
            }
            double nowW = steadyNowSec();
            if ((nowW - lastWheelSec_) > 0.35 || (wheelAccum_ != 0.0f && ((wheelAccum_ > 0.0f) != (delta > 0.0f)))) {
                wheelAccum_ = 0.0f;
            }
            lastWheelSec_ = nowW;
            wheelAccum_ += delta;
            while (wheelAccum_ >= 120.0f) {
                stepWheel(-1);
                wheelAccum_ -= 120.0f;
            }
            while (wheelAccum_ <= -120.0f) {
                stepWheel(1);
                wheelAccum_ += 120.0f;
            }
            dirty_ = true;
            return 0;
        }

        case WM_KEYDOWN: {
            bool isRepeat = ((lParam & (1LL << 30)) != 0);
            handleKeyDown(wParam, isRepeat);
            dirty_ = true;
            return 0;
        }

        case WM_CHAR:
            if (hud_.isPresetInputFocused()) {
                hud_.handleCharInput(static_cast<wchar_t>(wParam));
                dirty_ = true;
            }
            return 0;

        case WM_CLOSE:
            ::PostQuitMessage(0);
            return 0;

        default:
            return ::DefWindowProcW(hwnd, msg, wParam, lParam);
        }
    }

    void processIpcCommands(bool& running) {
        auto cmds = ipc_.drainCommands();
        for (auto& cmd : cmds) {
            if (cmd.type == IpcCommand::Type::Shutdown) {
                running = false;
                return;
            }
            if (cmd.type == IpcCommand::Type::Hide) {
                bool imm = cmd.payload.boolean("immediate", false);
                beginDismiss(imm);
                continue;
            }
            if (cmd.type == IpcCommand::Type::Show) {
                parseSnapshotJson(cmd.payload, snap_, false);
                clampSelection();
                syncWindowGeometry();
                layout_.resetForSnapshot(snap_, true);
                hud_.closeContextMenu();
                hud_.setDrawerOpen(false);
                presentWindow();
                continue;
            }
            if (cmd.type == IpcCommand::Type::Update) {
                std::string prevView = snap_.viewMode;
                int prevSel = snap_.selectedIndex;
                parseSnapshotJson(cmd.payload, snap_, true);
                clampSelection();
                syncWindowGeometry();
                if (snap_.viewMode != prevView) {
                    layout_.onViewModeChanged(snap_);
                } else if (snap_.selectedIndex != prevSel) {
                    layout_.onSelectionChanged(snap_, false);
                }
                dirty_ = true;
            }
        }
    }

    void clampSelection() {
        if (snap_.items.empty()) {
            snap_.selectedIndex = -1;
        } else {
            snap_.selectedIndex = std::clamp(snap_.selectedIndex, 0, static_cast<int>(snap_.items.size()) - 1);
        }
    }

    void syncWindowGeometry() {
        int physX = static_cast<int>(std::lround(snap_.screenX * snap_.dpr));
        int physY = static_cast<int>(std::lround(snap_.screenY * snap_.dpr));
        int physW = std::max(1, static_cast<int>(std::lround(snap_.screenW * snap_.dpr)));
        int physH = std::max(1, static_cast<int>(std::lround(snap_.screenH * snap_.dpr)));

        if (physX != lastPhysX_ || physY != lastPhysY_ || physW != lastPhysW_ || physH != lastPhysH_) {
            ::SetWindowPos(hwnd_, HWND_TOPMOST, physX, physY, physW, physH, SWP_NOACTIVATE);
            lastPhysX_ = physX;
            lastPhysY_ = physY;
            lastPhysW_ = physW;
            lastPhysH_ = physH;
        }
        if (snap_.screenW != renderer_.width() || snap_.screenH != renderer_.height() || std::fabs(snap_.dpr - renderer_.dpr()) > 0.01f) {
            renderer_.resize(snap_.screenW, snap_.screenH, snap_.dpr);
        }
    }

    void presentWindow() {
        syncWindowGeometry();
        visible_ = true;
        closing_ = false;
        reveal_ = 0.0f;
        revealAnimStartSec_ = steadyNowSec();
        openedAtSec_ = revealAnimStartSec_;
        lastNavSec_ = revealAnimStartSec_;
        lastHoverChangeSec_ = revealAnimStartSec_;
        ewmaFrameMs_ = 8.0;
        wheelAccum_ = 0.0f;
        dirty_ = true;

        ipc_.setStatus(true, renderer_.hwVideoSupported());

        ::ShowWindow(hwnd_, SW_SHOW);
        ::SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
        HWND fg = ::GetForegroundWindow();
        DWORD fgTid = fg ? ::GetWindowThreadProcessId(fg, nullptr) : 0;
        DWORD curTid = ::GetCurrentThreadId();
        bool attached = (fgTid != 0 && fgTid != curTid && ::AttachThreadInput(curTid, fgTid, TRUE) != 0);
        ::BringWindowToTop(hwnd_);
        ::SetForegroundWindow(hwnd_);
        ::SetActiveWindow(hwnd_);
        ::SetFocus(hwnd_);
        if (attached) {
            ::AttachThreadInput(curTid, fgTid, FALSE);
        }
    }

    void beginDismiss(bool immediate) {
        if (!visible_ && !closing_) return;
        hud_.closeContextMenu();
        hud_.setDrawerOpen(false);
        videoPool_.pauseAll(steadyNowSec());

        if (immediate) {
            visible_ = false;
            closing_ = false;
            reveal_ = 0.0f;
            ::ShowWindow(hwnd_, SW_HIDE);
            ipc_.setStatus(false, renderer_.hwVideoSupported());
            pushSimpleEvent("dismiss");
            if (demoExitOnDismiss_) ::PostQuitMessage(0);
            return;
        }
        if (!closing_) {
            closing_ = true;
            closeStartReveal_ = reveal_;
            closeAnimStartSec_ = steadyNowSec();
            dirty_ = true;
        }
    }

    void finishDismiss() {
        visible_ = false;
        closing_ = false;
        reveal_ = 0.0f;
        ::ShowWindow(hwnd_, SW_HIDE);
        ipc_.setStatus(false, renderer_.hwVideoSupported());
        pushSimpleEvent("dismiss");
        if (demoExitOnDismiss_) ::PostQuitMessage(0);
    }

    void pushSimpleEvent(const std::string& type) {
        json::Value ev = json::Value::makeObject();
        ev.o["type"] = json::Value::makeString(type);
        ipc_.pushEvent(std::move(ev));
    }

    void pushItemEvent(const std::string& type, int itemIdx) {
        if (itemIdx < 0 || itemIdx >= static_cast<int>(snap_.items.size())) return;
        const auto& it = snap_.items[static_cast<size_t>(itemIdx)];
        json::Value ev = json::Value::makeObject();
        ev.o["type"] = json::Value::makeString(type);
        ev.o["index"] = json::Value::makeNumber(static_cast<double>(itemIdx));
        ev.o["id"] = json::Value::makeString(it.id);
        ev.o["norm"] = json::Value::makeString(it.norm);
        ev.o["kind"] = json::Value::makeString(it.kind);
        ipc_.pushEvent(std::move(ev));
    }

    void selectIndex(int newIdx) {
        if (snap_.items.empty()) return;
        int clamped = std::clamp(newIdx, 0, static_cast<int>(snap_.items.size()) - 1);
        if (clamped == snap_.selectedIndex) return;
        lastNavDir_ = (clamped > snap_.selectedIndex) ? 1 : -1;
        snap_.selectedIndex = clamped;
        lastNavSec_ = steadyNowSec();
        layout_.onSelectionChanged(snap_, false);
        pushItemEvent("select", clamped);
        dirty_ = true;
    }

    void stepSelection(int delta) {
        if (snap_.items.empty()) return;
        if (delta != 0) lastNavDir_ = (delta > 0) ? 1 : -1;
        int newIdx = snap_.selectedIndex;
        layout_.stepBy(snap_, delta, newIdx);
        lastNavSec_ = steadyNowSec();
        if (newIdx != snap_.selectedIndex) {
            snap_.selectedIndex = newIdx;
            pushItemEvent("select", newIdx);
        }
        dirty_ = true;
    }

    void stepVertical(int rowDelta) {
        if (snap_.items.empty()) return;
        int newIdx = snap_.selectedIndex;
        layout_.stepVertical(snap_, rowDelta, newIdx);
        lastNavSec_ = steadyNowSec();
        if (newIdx != snap_.selectedIndex) {
            snap_.selectedIndex = newIdx;
            pushItemEvent("select", newIdx);
        }
        dirty_ = true;
    }

    void stepWheel(int delta) {
        if (snap_.items.empty()) return;
        if (delta != 0) lastNavDir_ = (delta > 0) ? 1 : -1;
        int newIdx = snap_.selectedIndex;
        layout_.stepWheel(snap_, delta, newIdx);
        lastNavSec_ = steadyNowSec();
        if (newIdx != snap_.selectedIndex) {
            snap_.selectedIndex = newIdx;
            pushItemEvent("select", newIdx);
        }
        dirty_ = true;
    }

    void handleKeyDown(WPARAM vk, bool isRepeat) {
        if (hud_.isPresetInputFocused()) {
            HudAction act;
            hud_.handleKeyDown(vk, act);
            applyHudAction(act);
            return;
        }
        switch (vk) {
        case VK_ESCAPE:
            if (isRepeat) return;
            if (hud_.isContextMenuOpen()) { hud_.closeContextMenu(); return; }
            if (hud_.isDrawerOpen()) { hud_.setDrawerOpen(false); return; }
            beginDismiss(false);
            return;
        case VK_RETURN:
            if (isRepeat) return;
            if (!hud_.isDrawerOpen() && snap_.selectedIndex >= 0 && snap_.selectedIndex < static_cast<int>(snap_.items.size())) {
                pushItemEvent("activate", snap_.selectedIndex);
            }
            return;
        case VK_LEFT:
            stepSelection(-1);
            return;
        case VK_RIGHT:
            stepSelection(1);
            return;
        case VK_UP:
            stepVertical(-1);
            return;
        case VK_DOWN:
            stepVertical(1);
            return;
        case VK_TAB:
            stepSelection((::GetKeyState(VK_SHIFT) & 0x8000) ? -1 : 1);
            return;
        case VK_PRIOR: // PageUp
            stepSelection(-5);
            return;
        case VK_NEXT: // PageDown
            stepSelection(5);
            return;
        case VK_HOME:
            selectIndex(0);
            return;
        case VK_END:
            if (!snap_.items.empty()) selectIndex(static_cast<int>(snap_.items.size()) - 1);
            return;
        case 'F':
            if (!isRepeat && snap_.selectedIndex >= 0 && snap_.selectedIndex < static_cast<int>(snap_.items.size())) {
                auto& it = snap_.items[static_cast<size_t>(snap_.selectedIndex)];
                it.isFavorite = !it.isFavorite;
                pushItemEvent("toggleFavorite", snap_.selectedIndex);
            }
            return;
        case 'L':
            if (!isRepeat) {
                hud_.setDrawerOpen(!hud_.isDrawerOpen());
            }
            return;
        default:
            break;
        }
    }

    void handleMouseDown(float mx, float my, bool rightBtn) {
        float winW = static_cast<float>(snap_.screenW);
        float winH = static_cast<float>(snap_.screenH);

        HudAction hudAct = hud_.onMouseDown(snap_, lastFrameOut_, mx, my, rightBtn, winW, winH);
        if (hudAct.type != HudAction::Type::None) {
            applyHudAction(hudAct);
            return;
        }

        if (hud_.isDrawerOpen()) {
            hud_.setDrawerOpen(false);
            return;
        }

        LayoutHit hit = layout_.hitTest(snap_, mx, my, winW, winH);
        if (hit.isRadialHub) {
            if (!rightBtn && snap_.selectedIndex >= 0) {
                pushItemEvent("activate", snap_.selectedIndex);
            }
            return;
        }
        if (hit.itemIndex >= 0 && hit.itemIndex < static_cast<int>(snap_.items.size())) {
            if (rightBtn) {
                if (LayoutEngine::isWrappingView(snap_.viewMode) && hit.virtualIndex != -1) {
                    layout_.setRadialTargetVirtual(hit.virtualIndex, false);
                }
                selectIndex(hit.itemIndex);
                hud_.openContextMenu(hit.itemIndex, mx, my, winW, winH);
                return;
            }
            if (hit.itemIndex == snap_.selectedIndex) {
                pushItemEvent("activate", hit.itemIndex);
            } else {
                if (LayoutEngine::isWrappingView(snap_.viewMode) && hit.virtualIndex != -1) {
                    layout_.setRadialTargetVirtual(hit.virtualIndex, false);
                }
                selectIndex(hit.itemIndex);
            }
            return;
        }

        // Empty background click -> dismiss
        beginDismiss(false);
    }

    void applyHudAction(const HudAction& act) {
        switch (act.type) {
        case HudAction::Type::None:
        case HudAction::Type::Consumed:
        case HudAction::Type::CloseContextMenu:
            return;
        case HudAction::Type::ToggleFavorite:
        case HudAction::Type::CtxToggleFavorite: {
            int idx = (act.type == HudAction::Type::CtxToggleFavorite) ? act.intVal : snap_.selectedIndex;
            if (idx >= 0 && idx < static_cast<int>(snap_.items.size())) {
                snap_.items[static_cast<size_t>(idx)].isFavorite = !snap_.items[static_cast<size_t>(idx)].isFavorite;
                pushItemEvent("toggleFavorite", idx);
            }
            return;
        }
        case HudAction::Type::CtxApply:
            pushItemEvent("activate", act.intVal);
            return;
        case HudAction::Type::CtxOpenManager:
            beginDismiss(true);
            pushSimpleEvent("openManager");
            return;
        case HudAction::Type::CtxOpenFolder: {
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("openFolder");
            ev.o["path"] = json::Value::makeString(act.strVal);
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::CycleMonitor: {
            int n = std::max(1, snap_.screenCount);
            if (n <= 1) {
                auto it = std::find(snap_.lockedMonitors.begin(), snap_.lockedMonitors.end(), 0);
                if (it != snap_.lockedMonitors.end()) snap_.lockedMonitors.erase(it);
                else snap_.lockedMonitors.push_back(0);
                json::Value ev = json::Value::makeObject();
                ev.o["type"] = json::Value::makeString("toggleMonitorLock");
                ev.o["monitor"] = json::Value::makeNumber(0.0);
                ipc_.pushEvent(std::move(ev));
                return;
            }
            if (snap_.pickerTargetMonitor < 0) snap_.pickerTargetMonitor = 0;
            else if (snap_.pickerTargetMonitor + 1 < n) snap_.pickerTargetMonitor += 1;
            else snap_.pickerTargetMonitor = -1;
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("setMonitor");
            ev.o["monitor"] = json::Value::makeNumber(static_cast<double>(snap_.pickerTargetMonitor));
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::SetMonitor: {
            snap_.pickerTargetMonitor = act.intVal;
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("setMonitor");
            ev.o["monitor"] = json::Value::makeNumber(static_cast<double>(act.intVal));
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::ToggleMonitorLock: {
            int m = act.intVal;
            auto it = std::find(snap_.lockedMonitors.begin(), snap_.lockedMonitors.end(), m);
            if (it != snap_.lockedMonitors.end()) snap_.lockedMonitors.erase(it);
            else snap_.lockedMonitors.push_back(m);
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("toggleMonitorLock");
            ev.o["monitor"] = json::Value::makeNumber(static_cast<double>(m));
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::ToggleDrawer:
            hud_.setDrawerOpen(!hud_.isDrawerOpen());
            return;
        case HudAction::Type::CloseDrawer:
            hud_.setDrawerOpen(false);
            return;
        case HudAction::Type::ApplyPreset: {
            for (const auto& p : snap_.layoutPresets) {
                if (p.id == act.strVal) {
                    snap_.viewMode = p.viewMode;
                    snap_.slicePreset = p.slicePreset;
                    snap_.sliceSkew = p.sliceSkew;
                    snap_.sliceRoundCorners = p.sliceRoundCorners;
                    snap_.hexRadius = p.hexRadius;
                    snap_.hexArc = p.hexArc;
                    lastNavSec_ = steadyNowSec();
                    layout_.onViewModeChanged(snap_);
                    break;
                }
            }
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("applyPreset");
            ev.o["id"] = json::Value::makeString(act.strVal);
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::DeletePreset: {
            snap_.layoutPresets.erase(
                std::remove_if(snap_.layoutPresets.begin(), snap_.layoutPresets.end(),
                    [&](const LayoutPreset& p) { return !p.builtin && p.id == act.strVal; }),
                snap_.layoutPresets.end());
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("deletePreset");
            ev.o["id"] = json::Value::makeString(act.strVal);
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::SavePreset: {
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("savePreset");
            ev.o["name"] = json::Value::makeString(act.strVal);
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::SetViewMode: {
            if (snap_.viewMode != act.strVal) {
                snap_.viewMode = act.strVal;
                lastNavSec_ = steadyNowSec();
                layout_.onViewModeChanged(snap_);
            }
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("setViewMode");
            ev.o["viewMode"] = json::Value::makeString(act.strVal);
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::SetSlicePreset: {
            snap_.slicePreset = act.strVal;
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("setSlicePreset");
            ev.o["slicePreset"] = json::Value::makeString(act.strVal);
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::SetSliceSkew: {
            snap_.sliceSkew = std::clamp(act.intVal, 8, 60);
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("setSliceSkew");
            ev.o["sliceSkew"] = json::Value::makeNumber(static_cast<double>(snap_.sliceSkew));
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::SetHexRadius: {
            snap_.hexRadius = std::clamp(act.intVal, 74, 155);
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("setHexRadius");
            ev.o["hexRadius"] = json::Value::makeNumber(static_cast<double>(snap_.hexRadius));
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::ToggleHexArc: {
            snap_.hexArc = !snap_.hexArc;
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("toggleHexArc");
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::ToggleRoundCorners: {
            snap_.sliceRoundCorners = !snap_.sliceRoundCorners;
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("toggleRoundCorners");
            ipc_.pushEvent(std::move(ev));
            return;
        }
        case HudAction::Type::ToggleSource: {
            json::Value ev = json::Value::makeObject();
            ev.o["type"] = json::Value::makeString("toggleSource");
            ev.o["source"] = json::Value::makeString(act.strVal);
            ipc_.pushEvent(std::move(ev));
            return;
        }
        }
    }

    bool tickAndRender(double nowSec, float dt) {
        if (renderer_.deviceLost()) {
            videoPool_.shutdown();
            imageCache_.shutdown();
            hud_.shutdown();
            if (!renderer_.handleDeviceLost(hwnd_)) return false;
            videoPool_.init(renderer_.d3dDevice(), renderer_.d3dContext(), renderer_.hwVideoSupported());
            imageCache_.init(renderer_.d3dDevice(), defaultNetCacheDir());
            hud_.init(renderer_.d2dContext(), renderer_.dwriteFactory(), snap_.fontFamily);
        }

        // Open/close cubic reveal animation (matching DesktopPickerWindow.qml: 170ms OutCubic / 120ms InCubic)
        bool revealAnimating = false;
        if (closing_) {
            float t = clamp01(static_cast<float>((nowSec - closeAnimStartSec_) / 0.12));
            float ease = t * t * t;
            reveal_ = closeStartReveal_ * (1.0f - ease);
            if (t >= 1.0f) {
                finishDismiss();
                return false;
            }
            revealAnimating = true;
        } else if (reveal_ < 1.0f) {
            float t = clamp01(static_cast<float>((nowSec - revealAnimStartSec_) / 0.17));
            float inv = 1.0f - t;
            reveal_ = 1.0f - inv * inv * inv;
            revealAnimating = (t < 1.0f);
        }

        float winW = static_cast<float>(snap_.screenW);
        float winH = static_cast<float>(snap_.screenH);
        bool physicsActive = layout_.tick(snap_, dt, winW, winH, reveal_);
        lastFrameOut_ = layout_.buildFrame(snap_, winW, winH, reveal_);

        // Instant-play multi-tile D3D11VA video scheduler + proactive frame-0 neighbor pre-warmer:
        // - Active & parked decoders NEVER freeze while scrolling (fluid skwdwall-grade switching!)
        // - Focused + visible neighbors play simultaneously at native FPS (up to per-view HW budget)
        // - Upcoming neighbors ahead in scroll direction silently pre-decode frame 0 into VRAM
        //   and sleep at 0% GPU/CPU so switching to them plays live in <1ms with zero static fallback!
        std::vector<VideoSlotRequest> desiredVideos;
        std::vector<std::string> prewarmPaths;
        bool fastScrolling = lastFrameOut_.cameraMoving && ((nowSec - lastNavSec_) < 0.08);
        bool allowSecondaryColdOpen = !closing_ && !fastScrolling && (reveal_ >= 0.55f);

        if (!closing_) {
            int maxVideos = LayoutEngine::maxConcurrentVideosFor(snap_.viewMode);
            if (maxVideos > 2 && ewmaFrameMs_ > 20.0) {
                maxVideos = std::max(2, maxVideos - 2);
            } else if (maxVideos > 1 && ewmaFrameMs_ > 26.0) {
                maxVideos = std::max(1, maxVideos - 1);
            }
            if (!renderer_.hwVideoSupported()) {
                maxVideos = 1;
            }

            // Locate focused card screen center for proximity ranking in 2D views (wall/hex/mosaic)
            float focusCx = winW * 0.5f;
            float focusCy = winH * 0.5f;
            for (const auto& c : lastFrameOut_.cards) {
                if (c.isFocused) {
                    focusCx = c.x + c.w * 0.5f;
                    focusCy = c.y + c.h * 0.5f;
                    break;
                }
            }

            struct LiveCand {
                int itemIdx;
                std::string path;
                bool isPrimary;
                bool isHovered;
                float score; // lower is higher priority
            };
            std::vector<LiveCand> cands;
            int hovIdx = layout_.hoveredIndex();
            bool hoverSettled = (hovIdx >= 0 && (nowSec - lastHoverChangeSec_) >= 0.08);

            for (const auto& c : lastFrameOut_.cards) {
                if (!c.allowVideo || c.opacity < 0.18f) continue;
                if (c.itemIndex < 0 || c.itemIndex >= static_cast<int>(snap_.items.size())) continue;
                const auto& it = snap_.items[static_cast<size_t>(c.itemIndex)];
                if (it.videoPath.empty()) continue;

                bool isPri = (c.itemIndex == lastFrameOut_.focusedItemIndex && c.isFocused);
                bool isHov = (!isPri && hoverSettled && c.itemIndex == hovIdx);
                float cx = c.x + c.w * 0.5f;
                float cy = c.y + c.h * 0.5f;
                float dist = std::hypot(cx - focusCx, cy - focusCy);
                float sc = isPri ? -1e9f : (isHov ? -1e6f : dist);
                cands.push_back({c.itemIndex, it.videoPath, isPri, isHov, sc});
            }

            std::stable_sort(cands.begin(), cands.end(), [](const LiveCand& a, const LiveCand& b) {
                return a.score < b.score;
            });

            for (const auto& cd : cands) {
                if (static_cast<int>(desiredVideos.size()) >= maxVideos) break;
                bool dup = false;
                for (const auto& dv : desiredVideos) {
                    if (dv.path == cd.path) { dup = true; break; }
                }
                if (dup) continue;
                desiredVideos.push_back({cd.path, cd.isPrimary, cd.isHovered});
            }

            // Build proactive frame-0 pre-warm list radiating outwards in scroll direction
            int totalItems = static_cast<int>(snap_.items.size());
            if (renderer_.hwVideoSupported() && totalItems > 1 && snap_.selectedIndex >= 0) {
                bool wraps = (snap_.viewMode == "radial" || snap_.viewMode == "orbit");
                auto tryAddPrewarm = [&](int idx) {
                    if (wraps) {
                        idx = ((idx % totalItems) + totalItems) % totalItems;
                    } else if (idx < 0 || idx >= totalItems) {
                        return;
                    }
                    const std::string& vp = snap_.items[static_cast<size_t>(idx)].videoPath;
                    if (vp.empty()) return;
                    for (const auto& dv : desiredVideos) {
                        if (dv.path == vp) return;
                    }
                    for (const auto& pw : prewarmPaths) {
                        if (pw == vp) return;
                    }
                    prewarmPaths.push_back(vp);
                };
                int dir = (lastNavDir_ >= 0) ? 1 : -1;
                int maxReach = std::min(totalItems, 12);
                for (int step = 1; step <= maxReach && prewarmPaths.size() < 12u; ++step) {
                    tryAddPrewarm(snap_.selectedIndex + step * dir);
                    if (prewarmPaths.size() < 12u) {
                        tryAddPrewarm(snap_.selectedIndex - step * dir);
                    }
                }
            }
        }
        videoPool_.syncDesired(desiredVideos, nowSec, fastScrolling, allowSecondaryColdOpen, 0.045, prewarmPaths);

        // Transparent clear with 1/255 alpha so mouse hit-testing captures background clicks cleanly
        if (!renderer_.beginFrame({0.0f, 0.0f, 0.0f, 0.004f * reveal_})) {
            return false;
        }

        bool videoRunning = videoPool_.hasPlayingVideo();
        for (const auto& cmd : lastFrameOut_.cards) {
            if (cmd.itemIndex < 0 || cmd.itemIndex >= static_cast<int>(snap_.items.size())) continue;
            const auto& it = snap_.items[static_cast<size_t>(cmd.itemIndex)];

            VideoFrameView vid;
            if (cmd.allowVideo && !it.videoPath.empty()) {
                vid = videoPool_.frameViewFor(it.videoPath, nowSec);
            }

            // Skip static still texture work when live GPU video is already at full opacity!
            bool fullyLiveVideo = (vid.ySrv != nullptr && vid.liveAlpha >= 0.995f);
            StillTextureView fastStill{};
            StillTextureView hiStill{};
            if (!fullyLiveVideo) {
                const std::string& fastSrc = !it.fastThumbPath.empty() ? it.fastThumbPath : it.hdPreviewPath;
                const std::string& hiSrc = !it.hdPreviewPath.empty() ? it.hdPreviewPath : it.fastThumbPath;
                if (!fastSrc.empty()) {
                    fastStill = imageCache_.lookupOrRequest(fastSrc, 960, nowSec, cmd.isFocused);
                }
                if (cmd.allowHiRes && !hiSrc.empty()) {
                    hiStill = imageCache_.lookupOrRequest(hiSrc, 2560, nowSec, cmd.isFocused);
                }
            }

            renderer_.drawCard(cmd, fastStill, hiStill, vid);
        }

        if (auto* d2d = renderer_.begin2D()) {
            hud_.render(d2d, snap_, lastFrameOut_, winW, winH, reveal_);
            renderer_.end2D();
        }
        renderer_.endFrame(true);
        ipc_.setStatus(visible_, renderer_.hwVideoSupported(), snap_.selectedIndex, static_cast<int>(videoPool_.activeCount()), snap_.viewMode);

        bool waitForSettle = !closing_ && videoPool_.hasPendingStagger();
        bool stillBusy = dirty_ || revealAnimating || physicsActive || videoRunning || waitForSettle || imageCache_.hasPending();
        dirty_ = false;
        return stillBusy;
    }

    void shutdown() {
        ipc_.stop();
        videoPool_.shutdown();
        imageCache_.shutdown();
        hud_.shutdown();
        renderer_.shutdown();
        if (hwnd_) {
            ::DestroyWindow(hwnd_);
            hwnd_ = nullptr;
        }
        if (parentHandle_) {
            ::CloseHandle(parentHandle_);
            parentHandle_ = nullptr;
        }
        if (!portFile_.empty()) {
            ::DeleteFileW(utf8ToWide(portFile_).c_str());
        }
    }

    HWND hwnd_ = nullptr;
    DWORD parentPid_ = 0;
    HANDLE parentHandle_ = nullptr;
    std::string portFile_;

    GpuRenderer renderer_;
    VideoPool videoPool_;
    ImageCache imageCache_;
    LayoutEngine layout_;
    HudOverlay hud_;
    IpcServer ipc_;

    PickerSnapshot snap_;
    LayoutFrameOutput lastFrameOut_;

    bool visible_ = false;
    bool closing_ = false;
    bool dirty_ = true;
    bool mouseTracking_ = false;
    bool demoExitOnDismiss_ = false;
    float reveal_ = 0.0f;
    float closeStartReveal_ = 1.0f;
    double revealAnimStartSec_ = 0.0;
    double closeAnimStartSec_ = 0.0;
    double openedAtSec_ = 0.0;
    double lastNavSec_ = 0.0;
    int lastNavDir_ = 1;
    double lastWheelSec_ = 0.0;
    double lastHoverChangeSec_ = 0.0;
    double ewmaFrameMs_ = 8.0;
    float wheelAccum_ = 0.0f;
    bool sliderDirtySkew_ = false;
    bool sliderDirtyHex_ = false;

    int lastPhysX_ = -99999;
    int lastPhysY_ = -99999;
    int lastPhysW_ = 0;
    int lastPhysH_ = 0;
};

bool probeLocalDaemonHealth(uint16_t port, const std::string& token) {
    if (port == 0) return false;
    HINTERNET hSess = WinHttpOpen(L"MatterPickerProbe/1.0", WINHTTP_ACCESS_TYPE_NO_PROXY, nullptr, nullptr, 0);
    if (!hSess) return false;
    WinHttpSetTimeouts(hSess, 400, 400, 500, 500);
    HINTERNET hConn = WinHttpConnect(hSess, L"127.0.0.1", port, 0);
    bool ok = false;
    if (hConn) {
        HINTERNET hReq = WinHttpOpenRequest(hConn, L"GET", L"/health", nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, 0);
        if (hReq) {
            std::wstring hdr = L"X-Matter-Token: " + utf8ToWide(token) + L"\r\n";
            if (WinHttpSendRequest(hReq, hdr.c_str(), static_cast<DWORD>(hdr.size()), nullptr, 0, 0, 0) &&
                WinHttpReceiveResponse(hReq, nullptr)) {
                DWORD status = 0;
                DWORD sz = sizeof(status);
                if (WinHttpQueryHeaders(hReq, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, nullptr, &status, &sz, nullptr) && status == 200) {
                    ok = true;
                }
            }
            WinHttpCloseHandle(hReq);
        }
        WinHttpCloseHandle(hConn);
    }
    WinHttpCloseHandle(hSess);
    return ok;
}

int runStartDaemonCli(const std::string& portFile, DWORD parentPid, const std::string& cacheDir) {
    if (portFile.empty()) {
        std::fputs("{\"ok\":false,\"error\":\"--port-file required for --start-daemon\"}\n", stdout);
        std::fflush(stdout);
        return 1;
    }

    auto readPortFileJson = [&](json::Value& out) -> bool {
        std::ifstream ifs(std::filesystem::path(utf8ToWide(portFile)), std::ios::binary);
        if (!ifs) return false;
        std::string raw((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
        return !raw.empty() && json::parse(raw, out) && out.isObject();
    };

    // 1. Reuse existing healthy daemon if port-file points to a live instance
    json::Value existing;
    if (readPortFileJson(existing)) {
        uint16_t p = static_cast<uint16_t>(std::clamp(existing.i32("port", 0), 0, 65535));
        std::string tok = existing.str("token", "");
        if (p > 0 && probeLocalDaemonHealth(p, tok)) {
            existing.o["reused"] = json::Value::makeBool(true);
            std::string s = json::stringify(existing);
            std::fwrite(s.data(), 1, s.size(), stdout);
            std::fputc('\n', stdout);
            std::fflush(stdout);
            return 0;
        }
    }

    // 2. Remove stale port file & spawn detached daemon child
    ::DeleteFileW(utf8ToWide(portFile).c_str());

    wchar_t selfPath[4096]{};
    DWORD n = ::GetModuleFileNameW(nullptr, selfPath, 4096);
    if (n == 0 || n >= 4096) {
        std::fputs("{\"ok\":false,\"error\":\"GetModuleFileNameW failed\"}\n", stdout);
        std::fflush(stdout);
        return 1;
    }

    std::wstring cmd = L"\"";
    cmd += selfPath;
    cmd += L"\" --daemon --port-file \"";
    cmd += utf8ToWide(portFile);
    cmd += L"\"";
    if (parentPid != 0) {
        cmd += L" --parent-pid " + std::to_wstring(parentPid);
    }
    if (!cacheDir.empty()) {
        cmd += L" --cache-dir \"" + utf8ToWide(cacheDir) + L"\"";
    }

    std::vector<wchar_t> cmdBuf(cmd.begin(), cmd.end());
    cmdBuf.push_back(L'\0');

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    PROCESS_INFORMATION pi{};
    DWORD flags = CREATE_NO_WINDOW | DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP;
    if (!::CreateProcessW(selfPath, cmdBuf.data(), nullptr, nullptr, FALSE, flags, nullptr, nullptr, &si, &pi)) {
        std::fputs("{\"ok\":false,\"error\":\"CreateProcessW failed for daemon\"}\n", stdout);
        std::fflush(stdout);
        return 1;
    }
    ::CloseHandle(pi.hThread);

    // 3. Wait up to 4.5s for child daemon to write port-file and answer /health
    double t0 = steadyNowSec();
    bool ready = false;
    json::Value info;
    while (steadyNowSec() - t0 < 4.5) {
        if (::WaitForSingleObject(pi.hProcess, 0) == WAIT_OBJECT_0) {
            break;
        }
        if (readPortFileJson(info)) {
            uint16_t p = static_cast<uint16_t>(std::clamp(info.i32("port", 0), 0, 65535));
            std::string tok = info.str("token", "");
            if (p > 0 && probeLocalDaemonHealth(p, tok)) {
                ready = true;
                break;
            }
        }
        ::Sleep(25);
    }
    ::CloseHandle(pi.hProcess);

    if (ready) {
        info.o["reused"] = json::Value::makeBool(false);
        std::string s = json::stringify(info);
        std::fwrite(s.data(), 1, s.size(), stdout);
        std::fputc('\n', stdout);
        std::fflush(stdout);
        return 0;
    }
    std::fputs("{\"ok\":false,\"error\":\"daemon timed out before becoming ready\"}\n", stdout);
    std::fflush(stdout);
    return 1;
}

int runProbeVideoCli(const std::string& videoPath) {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET);

    Microsoft::WRL::ComPtr<ID3D11Device> dev;
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> ctx;
    D3D_FEATURE_LEVEL fls[] = {D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0};
    D3D_FEATURE_LEVEL fl{};
    bool hw = true;
    HRESULT hr = D3D11CreateDevice(
        nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
        D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT,
        fls, ARRAYSIZE(fls), D3D11_SDK_VERSION, &dev, &fl, &ctx);
    if (FAILED(hr)) {
        hw = false;
        hr = D3D11CreateDevice(
            nullptr, D3D_DRIVER_TYPE_WARP, nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            fls, ARRAYSIZE(fls), D3D11_SDK_VERSION, &dev, &fl, &ctx);
    }

    VideoProbeResult r;
    if (SUCCEEDED(hr) && dev) {
        Microsoft::WRL::ComPtr<ID3D10Multithread> mt;
        if (SUCCEEDED(dev.As(&mt)) && mt) mt->SetMultithreadProtected(TRUE);
        Microsoft::WRL::ComPtr<IMFDXGIDeviceManager> mgr;
        UINT token = 0;
        if (hw && SUCCEEDED(MFCreateDXGIDeviceManager(&token, &mgr)) && mgr) {
            mgr->ResetDevice(dev.Get(), token);
        }
        r = VideoPlayer::probeFile(dev.Get(), ctx.Get(), mgr.Get(), hw, videoPath);
    } else {
        r.error = "D3D11CreateDevice failed";
    }

    json::Value out = json::Value::makeObject();
    out.o["ok"] = json::Value::makeBool(r.ok);
    out.o["usedHardware"] = json::Value::makeBool(r.usedHardware);
    out.o["isNv12"] = json::Value::makeBool(r.isNv12);
    out.o["codedW"] = json::Value::makeNumber(static_cast<double>(r.codedW));
    out.o["codedH"] = json::Value::makeNumber(static_cast<double>(r.codedH));
    out.o["displayW"] = json::Value::makeNumber(static_cast<double>(r.displayW));
    out.o["displayH"] = json::Value::makeNumber(static_cast<double>(r.displayH));
    out.o["fps"] = json::Value::makeNumber(r.fps);
    out.o["durationSec"] = json::Value::makeNumber(r.durationSec);
    out.o["firstFrameMs"] = json::Value::makeNumber(r.firstFrameMs);
    if (!r.error.empty()) out.o["error"] = json::Value::makeString(r.error);

    std::string s = json::stringify(out);
    std::fwrite(s.data(), 1, s.size(), stdout);
    std::fputc('\n', stdout);
    std::fflush(stdout);

    MFShutdown();
    CoUninitialize();
    return r.ok ? 0 : 1;
}

} // namespace

int wmain(int argc, wchar_t** argv) {
    ::SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

    std::vector<std::string> args;
    args.reserve(static_cast<size_t>(argc));
    for (int i = 0; i < argc; ++i) {
        args.push_back(wideToUtf8(argv[i]));
    }

    auto getArgVal = [&](const std::string& flag, const std::string& def = "") -> std::string {
        for (size_t i = 1; i + 1 < args.size(); ++i) {
            if (args[i] == flag) return args[i + 1];
        }
        return def;
    };
    auto hasFlag = [&](const std::string& flag) -> bool {
        for (size_t i = 1; i < args.size(); ++i) {
            if (args[i] == flag) return true;
        }
        return false;
    };

    // 1. D3D11VA Media Foundation single-shot video probe
    if (std::string probePath = getArgVal("--probe-video"); !probePath.empty()) {
        return runProbeVideoCli(probePath);
    }

    // 2. WGC self-test recorder (verifies WGC + bf=0, refs=1 H.264 MP4 encode end-to-end)
    if (std::string selfOut = getArgVal("--record-self-test"); !selfOut.empty()) {
        int w = std::max(320, std::atoi(getArgVal("--width", "1280").c_str()));
        int h = std::max(240, std::atoi(getArgVal("--height", "720").c_str()));
        int fps = std::clamp(std::atoi(getArgVal("--fps", "30").c_str()), 15, 60);
        double dur = clampf(static_cast<float>(std::atof(getArgVal("--duration", "2.0").c_str())), 1.0f, 10.0f);
        WeRecordResult r = WeRecorder::recordSelfTest(selfOut, w, h, fps, dur);
        json::Value out = json::Value::makeObject();
        out.o["ok"] = json::Value::makeBool(r.ok);
        out.o["mp4Path"] = json::Value::makeString(r.mp4Path);
        out.o["usedHardwareEncoder"] = json::Value::makeBool(r.usedHardwareEncoder);
        out.o["framesEncoded"] = json::Value::makeNumber(static_cast<double>(r.framesEncoded));
        out.o["elapsedSec"] = json::Value::makeNumber(r.elapsedSec);
        if (!r.error.empty()) out.o["error"] = json::Value::makeString(r.error);
        std::string s = json::stringify(out);
        std::fwrite(s.data(), 1, s.size(), stdout);
        std::fputc('\n', stdout);
        std::fflush(stdout);
        return r.ok ? 0 : 1;
    }

    // 3. WGC offscreen WE Scene/Web 1080p@30fps bf=0 refs=1 H.264 MP4 recorder
    std::string recSingle = getArgVal("--record-we");
    std::string recBatch = getArgVal("--record-we-batch");
    if (!recSingle.empty() || !recBatch.empty()) {
        std::vector<std::string> dirs;
        if (!recSingle.empty()) dirs.push_back(recSingle);
        else dirs = splitPipe(recBatch);

        WeRecordOptions opts;
        opts.weExePath = getArgVal("--we-exe");
        opts.width = std::clamp(std::atoi(getArgVal("--width", "1920").c_str()), 640, 3840);
        opts.height = std::clamp(std::atoi(getArgVal("--height", "1080").c_str()), 360, 2160);
        opts.fps = std::clamp(std::atoi(getArgVal("--fps", "30").c_str()), 15, 60);
        opts.durationSec = clampf(static_cast<float>(std::atof(getArgVal("--duration", "4.5").c_str())), 1.5f, 15.0f);
        opts.bitrate = std::clamp(std::atoi(getArgVal("--bitrate", "8000000").c_str()), 1500000, 25000000);
        opts.force = hasFlag("--force");
        opts.saveStill = !hasFlag("--no-still");

        auto results = WeRecorder::recordBatch(dirs, opts, getArgVal("--out-mp4"), getArgVal("--out-jpg"));
        json::Value root = json::Value::makeObject();
        json::Value arr = json::Value::makeArray();
        int okCount = 0;
        for (const auto& r : results) {
            if (r.ok) ++okCount;
            json::Value item = json::Value::makeObject();
            item.o["ok"] = json::Value::makeBool(r.ok);
            item.o["cached"] = json::Value::makeBool(r.cached);
            item.o["usedHardwareEncoder"] = json::Value::makeBool(r.usedHardwareEncoder);
            item.o["dir"] = json::Value::makeString(r.projectDir);
            item.o["mp4Path"] = json::Value::makeString(r.mp4Path);
            item.o["jpgPath"] = json::Value::makeString(r.jpgPath);
            item.o["framesEncoded"] = json::Value::makeNumber(static_cast<double>(r.framesEncoded));
            item.o["elapsedSec"] = json::Value::makeNumber(r.elapsedSec);
            if (!r.error.empty()) item.o["error"] = json::Value::makeString(r.error);
            arr.a.push_back(std::move(item));
        }
        root.o["ok"] = json::Value::makeBool(okCount > 0);
        root.o["count"] = json::Value::makeNumber(static_cast<double>(okCount));
        root.o["results"] = std::move(arr);
        std::string s = json::stringify(root);
        std::fwrite(s.data(), 1, s.size(), stdout);
        std::fputc('\n', stdout);
        std::fflush(stdout);
        return (okCount > 0) ? 0 : 1;
    }

    // 3b. Detached daemon launcher (idempotent: reuses existing healthy daemon or starts a new one)
    if (hasFlag("--start-daemon")) {
        DWORD parentPid = static_cast<DWORD>(std::strtoul(getArgVal("--parent-pid", "0").c_str(), nullptr, 10));
        return runStartDaemonCli(getArgVal("--port-file"), parentPid, getArgVal("--cache-dir"));
    }

    // 4. Daemon mode (default)
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    MFStartup(MF_VERSION, MFSTARTUP_NOSOCKET);

    uint16_t port = static_cast<uint16_t>(std::clamp(std::atoi(getArgVal("--port", "0").c_str()), 0, 65535));
    std::string token = getArgVal("--token");
    if (token.empty() && !hasFlag("--no-token")) {
        token = generateHexToken(16);
    }
    std::string portFile = getArgVal("--port-file");
    DWORD parentPid = static_cast<DWORD>(std::strtoul(getArgVal("--parent-pid", "0").c_str(), nullptr, 10));
    std::string cacheDir = getArgVal("--cache-dir");
    std::string demoDir = getArgVal("--demo");

    PickerApp app;
    int rc = 1;
    if (app.init(port, token, portFile, parentPid, cacheDir)) {
        if (!demoDir.empty()) {
            app.showDemoSnapshot(demoDir);
        }
        rc = app.run();
    } else {
        std::fputs("{\"ok\":false,\"error\":\"failed to initialize matter-picker daemon\"}\n", stdout);
        std::fflush(stdout);
    }

    MFShutdown();
    CoUninitialize();
    return rc;
}
