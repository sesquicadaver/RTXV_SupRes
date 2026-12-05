#pragma once

#include <atomic>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>
#include <thread>

namespace rtx {

/** Shared lifetime for accept/client work; outlives HlsServer after stop()/kill. */
struct HlsState {
  static constexpr int kMaxInflight = 32;

  std::atomic<bool> running{false};
  std::atomic<int> inflight{0};
  std::intptr_t listen_fd = -1;
  std::filesystem::path root;
};

class HlsServer {
 public:
  HlsServer() = default;
  ~HlsServer();

  HlsServer(const HlsServer&) = delete;
  HlsServer& operator=(const HlsServer&) = delete;

  bool start(const std::string& host, int port, const std::string& root, std::string& error);
  void stop();

  /** Bound TCP port after start (supports ephemeral port 0); -1 if not listening. */
  int bound_port() const;

  /** Current in-flight client handlers (for tests / diagnostics). */
  int inflight_count() const;

 private:
  std::shared_ptr<HlsState> state_;
  std::thread thread_;
};

}  // namespace rtx
