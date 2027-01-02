#pragma once

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "json_mini.h"

constexpr unsigned int WM_APP_IPC_CMD = 0x8000u + 42u;

struct IpcCommand {
    enum class Type {
        Show,
        Update,
        Hide,
        Shutdown
    };
    Type type = Type::Update;
    json::Value payload;
};

class IpcServer {
public:
    IpcServer() = default;
    ~IpcServer();

    bool start(void* targetHwnd, uint16_t requestedPort, const std::string& token);
    void stop();

    uint16_t port() const { return port_.load(std::memory_order_acquire); }
    const std::string& token() const { return token_; }

    void setStatus(bool visible, bool hwVideo, int selectedIndex = -1, int activeVideos = 0, const std::string& viewMode = "");
    void pushEvent(json::Value ev);
    std::vector<IpcCommand> drainCommands();

private:
    struct SeqEvent {
        uint64_t seq = 0;
        json::Value payload;
    };

    void acceptLoop();
    void handleClient(uintptr_t clientSock);
    void enqueueCommand(IpcCommand cmd);

    void* targetHwnd_ = nullptr;
    std::string token_;
    std::atomic<uint16_t> port_{0};
    std::atomic<bool> running_{false};
    std::atomic<bool> visible_{false};
    std::atomic<bool> hwVideo_{false};
    std::atomic<int> selectedIndex_{-1};
    std::atomic<int> activeVideos_{0};
    std::mutex viewModeMtx_;
    std::string viewMode_;
    std::atomic<int> activeHandlers_{0};

    uintptr_t listenSock_ = ~static_cast<uintptr_t>(0);
    bool wsaStarted_ = false;
    std::thread acceptThread_;

    std::mutex cmdMtx_;
    std::deque<IpcCommand> cmdQueue_;

    std::mutex evMtx_;
    std::condition_variable evCv_;
    uint64_t nextSeq_ = 0;
    std::deque<SeqEvent> events_;
};
