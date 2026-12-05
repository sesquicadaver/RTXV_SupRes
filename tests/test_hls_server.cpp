#include "check.hpp"
#include "hls_server.hpp"
#include "path_utf8.hpp"
#include "platform.hpp"

#include <atomic>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

namespace {

bool http_get(const std::string& host, int port, const std::string& path, std::string& body) {
  rtx::socket_startup();
  addrinfo hints {};
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* result = nullptr;
  const std::string port_text = std::to_string(port);
  if (getaddrinfo(host.c_str(), port_text.c_str(), &hints, &result) != 0) {
    return false;
  }
  std::intptr_t fd = -1;
  for (addrinfo* item = result; item != nullptr; item = item->ai_next) {
    fd = rtx::socket_open(item->ai_family, item->ai_socktype, item->ai_protocol);
    if (!rtx::socket_ok(fd)) {
      continue;
    }
#if defined(_WIN32)
    if (::connect(static_cast<SOCKET>(fd), item->ai_addr, static_cast<int>(item->ai_addrlen)) == 0) {
      break;
    }
#else
    if (::connect(static_cast<int>(fd), item->ai_addr, item->ai_addrlen) == 0) {
      break;
    }
#endif
    rtx::socket_close(fd);
    fd = -1;
  }
  freeaddrinfo(result);
  if (!rtx::socket_ok(fd)) {
    return false;
  }
  rtx::socket_timeouts(fd, 2000, 2000);
  const std::string request = "GET " + path + " HTTP/1.0\r\nHost: " + host + "\r\n\r\n";
  if (rtx::socket_send(fd, request.data(), request.size()) <= 0) {
    rtx::socket_close(fd);
    return false;
  }
  body.clear();
  char buffer[4096];
  for (;;) {
    const long got = rtx::socket_recv(fd, buffer, sizeof(buffer));
    if (got <= 0) {
      break;
    }
    body.append(buffer, buffer + got);
  }
  rtx::socket_close(fd);
  return body.find("HTTP/1.0 200") != std::string::npos;
}

void write_payload(const std::filesystem::path& path, std::size_t bytes) {
  std::ofstream out(path, std::ios::binary | std::ios::trunc);
  out << std::string(bytes, 'A');
}

}  // namespace

int main() {
  rtx::socket_startup();
  const auto root = std::filesystem::temp_directory_path() / ("rtx-hls-test-" + std::to_string(rtx::process_id()));
  std::error_code fs_error;
  std::filesystem::create_directories(root, fs_error);
  CHECK(!fs_error);
  write_payload(root / "index.m3u8", 128);
  // Larger segment keeps clients in respond_file during stop().
  write_payload(root / "seg.ts", 512 * 1024);

  rtx::HlsServer server;
  std::string error;
  CHECK(server.start("127.0.0.1", 0, rtx::utf8_from_path(root), error));
  const int port = server.bound_port();
  CHECK(port > 0);

  std::string body;
  CHECK(http_get("127.0.0.1", port, "/index.m3u8", body));

  std::atomic<int> peak{0};
  std::atomic<int> ok{0};
  std::vector<std::thread> clients;
  clients.reserve(40);
  for (int i = 0; i < 40; ++i) {
    clients.emplace_back([&] {
      std::string response;
      if (http_get("127.0.0.1", port, "/seg.ts", response)) {
        ok.fetch_add(1, std::memory_order_relaxed);
      }
    });
  }
  for (int sample = 0; sample < 100; ++sample) {
    const int current = server.inflight_count();
    int observed = peak.load(std::memory_order_relaxed);
    while (current > observed &&
           !peak.compare_exchange_weak(observed, current, std::memory_order_relaxed)) {
    }
    CHECK(current <= rtx::HlsState::kMaxInflight);
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }

  // stop() must return without waiting for clients; shared HlsState keeps them safe.
  server.stop();
  CHECK(server.bound_port() < 0);
  CHECK(server.inflight_count() == 0);

  for (std::thread& client : clients) {
    client.join();
  }
  CHECK(peak.load() <= rtx::HlsState::kMaxInflight);
  CHECK(ok.load() >= 1);

  std::filesystem::remove_all(root, fs_error);
  return rtx_test::result();
}
