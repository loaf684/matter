#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include "ipc_server.h"
#include "we_fast_control.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <cstring>

namespace {

constexpr size_t kMaxHeaderBytes = 64 * 1024;
constexpr size_t kMaxBodyBytes = 16 * 1024 * 1024;
constexpr size_t kMaxEvents = 256;

std::string toLowerAscii(std::string s) {
    for (char& c : s) {
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    }
    return s;
}

std::string trimAscii(const std::string& s) {
    size_t a = 0;
    while (a < s.size() && std::isspace(static_cast<unsigned char>(s[a]))) ++a;
    size_t b = s.size();
    while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) --b;
    return s.substr(a, b - a);
}

std::string queryParam(const std::string& query, const std::string& key) {
    size_t pos = 0;
    while (pos < query.size()) {
        size_t amp = query.find('&', pos);
        std::string pair = (amp == std::string::npos) ? query.substr(pos) : query.substr(pos, amp - pos);
        size_t eq = pair.find('=');
        if (eq != std::string::npos) {
            if (pair.substr(0, eq) == key) {
                return pair.substr(eq + 1);
            }
        }
        if (amp == std::string::npos) break;
        pos = amp + 1;
    }
    return {};
}

bool sendAll(SOCKET sock, const char* data, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        int n = ::send(sock, data + sent, static_cast<int>(std::min<size_t>(len - sent, 65536)), 0);
        if (n <= 0) return false;
        sent += static_cast<size_t>(n);
    }
    return true;
}

void sendHttpJson(SOCKET sock, int statusCode, const char* statusText, const std::string& body) {
    std::string resp =
        "HTTP/1.1 " + std::to_string(statusCode) + " " + statusText + "\r\n"
        "Content-Type: application/json; charset=utf-8\r\n"
        "Content-Length: " + std::to_string(body.size()) + "\r\n"
        "Cache-Control: no-store\r\n"
        "Connection: close\r\n"
        "\r\n";
    resp += body;
    sendAll(sock, resp.data(), resp.size());
}

} // namespace

IpcServer::~IpcServer() {
    stop();
}

bool IpcServer::start(void* targetHwnd, uint16_t requestedPort, const std::string& token) {
    stop();
    targetHwnd_ = targetHwnd;
    token_ = token;

    WSADATA wsa{};
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
        return false;
    }
    wsaStarted_ = true;

    SOCKET s = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) {
        stop();
        return false;
    }

    BOOL reuse = TRUE;
    ::setsockopt(s, SOL_SOCKET, SO_REUSEADDR, reinterpret_cast<const char*>(&reuse), sizeof(reuse));

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(requestedPort);

    if (::bind(s, reinterpret_cast<const sockaddr*>(&addr), sizeof(addr)) == SOCKET_ERROR) {
        ::closesocket(s);
        stop();
        return false;
    }
    if (::listen(s, SOMAXCONN) == SOCKET_ERROR) {
        ::closesocket(s);
        stop();
        return false;
    }

    sockaddr_in bound{};
    int boundLen = sizeof(bound);
    if (::getsockname(s, reinterpret_cast<sockaddr*>(&bound), &boundLen) == SOCKET_ERROR) {
        ::closesocket(s);
        stop();
        return false;
    }

    listenSock_ = static_cast<uintptr_t>(s);
    port_.store(ntohs(bound.sin_port), std::memory_order_release);
    running_.store(true, std::memory_order_release);
    acceptThread_ = std::thread(&IpcServer::acceptLoop, this);
    return true;
}

void IpcServer::stop() {
    running_.store(false, std::memory_order_release);
    if (listenSock_ != ~static_cast<uintptr_t>(0)) {
        SOCKET s = static_cast<SOCKET>(listenSock_);
        listenSock_ = ~static_cast<uintptr_t>(0);
        ::shutdown(s, SD_BOTH);
        ::closesocket(s);
    }
    evCv_.notify_all();
    if (acceptThread_.joinable()) {
        acceptThread_.join();
    }
    for (int i = 0; i < 60 && activeHandlers_.load(std::memory_order_acquire) > 0; ++i) {
        evCv_.notify_all();
        ::Sleep(10);
    }
    if (wsaStarted_) {
        WSACleanup();
        wsaStarted_ = false;
    }
    port_.store(0, std::memory_order_release);
}

void IpcServer::setStatus(bool visible, bool hwVideo, int selectedIndex, int activeVideos, const std::string& viewMode) {
    bool prevVis = visible_.exchange(visible, std::memory_order_acq_rel);
    hwVideo_.store(hwVideo, std::memory_order_release);
    if (selectedIndex >= -1) {
        selectedIndex_.store(selectedIndex, std::memory_order_release);
    }
    activeVideos_.store(activeVideos, std::memory_order_release);
    if (!viewMode.empty()) {
        std::lock_guard<std::mutex> lk(viewModeMtx_);
        viewMode_ = viewMode;
    }
    if (prevVis != visible) {
        evCv_.notify_all();
    }
}

void IpcServer::pushEvent(json::Value ev) {
    {
        std::lock_guard<std::mutex> lk(evMtx_);
        ++nextSeq_;
        events_.push_back({nextSeq_, std::move(ev)});
        while (events_.size() > kMaxEvents) {
            events_.pop_front();
        }
    }
    evCv_.notify_all();
}

std::vector<IpcCommand> IpcServer::drainCommands() {
    std::vector<IpcCommand> out;
    std::lock_guard<std::mutex> lk(cmdMtx_);
    out.reserve(cmdQueue_.size());
    while (!cmdQueue_.empty()) {
        out.push_back(std::move(cmdQueue_.front()));
        cmdQueue_.pop_front();
    }
    return out;
}

void IpcServer::enqueueCommand(IpcCommand cmd) {
    {
        std::lock_guard<std::mutex> lk(cmdMtx_);
        cmdQueue_.push_back(std::move(cmd));
    }
    if (targetHwnd_) {
        ::PostMessageW(static_cast<HWND>(targetHwnd_), WM_APP_IPC_CMD, 0, 0);
    }
}

void IpcServer::acceptLoop() {
    while (running_.load(std::memory_order_acquire)) {
        SOCKET ls = static_cast<SOCKET>(listenSock_);
        if (ls == INVALID_SOCKET) break;

        sockaddr_in peer{};
        int peerLen = sizeof(peer);
        SOCKET client = ::accept(ls, reinterpret_cast<sockaddr*>(&peer), &peerLen);
        if (client == INVALID_SOCKET) {
            if (!running_.load(std::memory_order_acquire)) break;
            ::Sleep(5);
            continue;
        }

        // Strict loopback check
        if (ntohl(peer.sin_addr.s_addr) != INADDR_LOOPBACK) {
            ::closesocket(client);
            continue;
        }

        activeHandlers_.fetch_add(1, std::memory_order_acq_rel);
        std::thread([this, sock = static_cast<uintptr_t>(client)]() {
            handleClient(sock);
            activeHandlers_.fetch_sub(1, std::memory_order_acq_rel);
        }).detach();
    }
}

void IpcServer::handleClient(uintptr_t clientSock) {
    SOCKET sock = static_cast<SOCKET>(clientSock);
    DWORD rcvTimeoutMs = 5000;
    DWORD sndTimeoutMs = 5000;
    ::setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&rcvTimeoutMs), sizeof(rcvTimeoutMs));
    ::setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, reinterpret_cast<const char*>(&sndTimeoutMs), sizeof(sndTimeoutMs));
    BOOL nodelay = TRUE;
    ::setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, reinterpret_cast<const char*>(&nodelay), sizeof(nodelay));

    std::string buf;
    buf.reserve(4096);
    char tmp[4096];
    size_t hdrEnd = std::string::npos;

    while (hdrEnd == std::string::npos && buf.size() < kMaxHeaderBytes) {
        int n = ::recv(sock, tmp, sizeof(tmp), 0);
        if (n <= 0) {
            ::closesocket(sock);
            return;
        }
        buf.append(tmp, static_cast<size_t>(n));
        hdrEnd = buf.find("\r\n\r\n");
    }
    if (hdrEnd == std::string::npos) {
        sendHttpJson(sock, 400, "Bad Request", "{\"ok\":false,\"error\":\"malformed headers\"}");
        ::closesocket(sock);
        return;
    }

    std::string headerBlock = buf.substr(0, hdrEnd);
    std::string body = buf.substr(hdrEnd + 4);

    size_t firstLineEnd = headerBlock.find("\r\n");
    std::string reqLine = (firstLineEnd == std::string::npos) ? headerBlock : headerBlock.substr(0, firstLineEnd);
    size_t sp1 = reqLine.find(' ');
    size_t sp2 = (sp1 != std::string::npos) ? reqLine.find(' ', sp1 + 1) : std::string::npos;
    if (sp1 == std::string::npos || sp2 == std::string::npos) {
        sendHttpJson(sock, 400, "Bad Request", "{\"ok\":false,\"error\":\"malformed request line\"}");
        ::closesocket(sock);
        return;
    }
    std::string method = reqLine.substr(0, sp1);
    std::string target = reqLine.substr(sp1 + 1, sp2 - sp1 - 1);
    std::string path = target;
    std::string query;
    size_t qpos = target.find('?');
    if (qpos != std::string::npos) {
        path = target.substr(0, qpos);
        query = target.substr(qpos + 1);
    }

    size_t contentLength = 0;
    std::string reqToken;
    size_t linePos = (firstLineEnd == std::string::npos) ? headerBlock.size() : (firstLineEnd + 2);
    while (linePos < headerBlock.size()) {
        size_t nextEnd = headerBlock.find("\r\n", linePos);
        std::string line = (nextEnd == std::string::npos)
            ? headerBlock.substr(linePos)
            : headerBlock.substr(linePos, nextEnd - linePos);
        size_t colon = line.find(':');
        if (colon != std::string::npos) {
            std::string hName = toLowerAscii(trimAscii(line.substr(0, colon)));
            std::string hVal = trimAscii(line.substr(colon + 1));
            if (hName == "content-length") {
                unsigned long long cl = std::strtoull(hVal.c_str(), nullptr, 10);
                if (cl > kMaxBodyBytes) {
                    sendHttpJson(sock, 413, "Payload Too Large", "{\"ok\":false,\"error\":\"body too large\"}");
                    ::closesocket(sock);
                    return;
                }
                contentLength = static_cast<size_t>(cl);
            } else if (hName == "x-matter-token") {
                reqToken = hVal;
            }
        }
        if (nextEnd == std::string::npos) break;
        linePos = nextEnd + 2;
    }

    if (reqToken.empty()) {
        reqToken = queryParam(query, "token");
    }

    if (!token_.empty() && reqToken != token_) {
        sendHttpJson(sock, 403, "Forbidden", "{\"ok\":false,\"error\":\"invalid token\"}");
        ::closesocket(sock);
        return;
    }

    while (body.size() < contentLength) {
        int n = ::recv(sock, tmp, sizeof(tmp), 0);
        if (n <= 0) break;
        size_t need = contentLength - body.size();
        body.append(tmp, std::min<size_t>(static_cast<size_t>(n), need));
    }
    if (body.size() > contentLength && contentLength > 0) {
        body.resize(contentLength);
    }

    if (method == "GET" && path == "/health") {
        json::Value resp = json::Value::makeObject();
        resp.o["ok"] = json::Value::makeBool(true);
        resp.o["pid"] = json::Value::makeNumber(static_cast<double>(::GetCurrentProcessId()));
        resp.o["port"] = json::Value::makeNumber(static_cast<double>(port_.load(std::memory_order_acquire)));
        resp.o["visible"] = json::Value::makeBool(visible_.load(std::memory_order_acquire));
        resp.o["hwVideo"] = json::Value::makeBool(hwVideo_.load(std::memory_order_acquire));
        resp.o["selectedIndex"] = json::Value::makeNumber(static_cast<double>(selectedIndex_.load(std::memory_order_acquire)));
        resp.o["activeVideos"] = json::Value::makeNumber(static_cast<double>(activeVideos_.load(std::memory_order_acquire)));
        {
            std::lock_guard<std::mutex> lk(viewModeMtx_);
            resp.o["viewMode"] = json::Value::makeString(viewMode_);
        }
        sendHttpJson(sock, 200, "OK", json::stringify(resp));
    } else if (method == "GET" && path == "/events") {
        uint64_t since = 0;
        if (auto s = queryParam(query, "since"); !s.empty()) {
            since = std::strtoull(s.c_str(), nullptr, 10);
        }
        int timeoutMs = 15000;
        if (auto t = queryParam(query, "timeout"); !t.empty()) {
            timeoutMs = std::clamp(std::atoi(t.c_str()), 0, 25000);
        }

        std::vector<SeqEvent> batch;
        uint64_t latestSeq = since;
        {
            std::unique_lock<std::mutex> lk(evMtx_);
            auto hasNew = [&]() {
                return !running_.load(std::memory_order_acquire) || nextSeq_ > since;
            };
            if (!hasNew() && timeoutMs > 0) {
                evCv_.wait_for(lk, std::chrono::milliseconds(timeoutMs), hasNew);
            }
            latestSeq = nextSeq_;
            for (const auto& e : events_) {
                if (e.seq > since) {
                    batch.push_back(e);
                }
            }
        }

        json::Value resp = json::Value::makeObject();
        resp.o["ok"] = json::Value::makeBool(true);
        resp.o["seq"] = json::Value::makeNumber(static_cast<double>(latestSeq));
        resp.o["visible"] = json::Value::makeBool(visible_.load(std::memory_order_acquire));
        json::Value arr = json::Value::makeArray();
        arr.a.reserve(batch.size());
        for (auto& e : batch) {
            arr.a.push_back(std::move(e.payload));
        }
        resp.o["events"] = std::move(arr);
        sendHttpJson(sock, 200, "OK", json::stringify(resp));
    } else if (method == "POST" && (path == "/show" || path == "/update")) {
        json::Value parsed;
        if (!body.empty()) {
            if (!json::parse(body, parsed)) {
                sendHttpJson(sock, 400, "Bad Request", "{\"ok\":false,\"error\":\"invalid json\"}");
                ::closesocket(sock);
                return;
            }
        } else {
            parsed = json::Value::makeObject();
        }
        IpcCommand cmd;
        cmd.type = (path == "/show") ? IpcCommand::Type::Show : IpcCommand::Type::Update;
        cmd.payload = std::move(parsed);
        enqueueCommand(std::move(cmd));
        sendHttpJson(sock, 200, "OK", "{\"ok\":true}");
    } else if (method == "POST" && path == "/hide") {
        json::Value parsed = json::Value::makeObject();
        if (!body.empty()) {
            json::parse(body, parsed);
        }
        IpcCommand cmd;
        cmd.type = IpcCommand::Type::Hide;
        cmd.payload = std::move(parsed);
        enqueueCommand(std::move(cmd));
        sendHttpJson(sock, 200, "OK", "{\"ok\":true}");
    } else if (method == "POST" && path == "/capture-desktop") {
        json::Value parsed = json::Value::makeObject();
        if (!body.empty()) {
            json::parse(body, parsed);
        }
        json::Value res = we_fast::handleCaptureDesktop(parsed);
        sendHttpJson(sock, 200, "OK", json::stringify(res));
    } else if (method == "POST" && path == "/apply-we") {
        json::Value parsed = json::Value::makeObject();
        if (!body.empty()) {
            json::parse(body, parsed);
        }
        json::Value res = we_fast::handleApplyWe(parsed);
        sendHttpJson(sock, 200, "OK", json::stringify(res));
    } else if (method == "POST" && path == "/shutdown") {
        IpcCommand cmd;
        cmd.type = IpcCommand::Type::Shutdown;
        enqueueCommand(std::move(cmd));
        sendHttpJson(sock, 200, "OK", "{\"ok\":true}");
    } else {
        sendHttpJson(sock, 404, "Not Found", "{\"ok\":false,\"error\":\"not found\"}");
    }

    ::closesocket(sock);
}
