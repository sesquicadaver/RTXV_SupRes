#include "hls_server.hpp"

#include "path_utf8.hpp"
#include "platform.hpp"

#include <algorithm>
#include <cstring>
#include <fstream>
#include <sstream>
#include <thread>
#include <vector>

namespace rtx {
namespace {

constexpr std::size_t kChunk = 64 * 1024;

std::string content_type(const std::filesystem::path& path) {
  if (path.extension() == ".m3u8") {
    return "application/vnd.apple.mpegurl";
  }
  if (path.extension() == ".ts") {
    return "video/mp2t";
  }
  return "application/octet-stream";
}

bool send_all(std::intptr_t fd, const char* data, std::size_t size) {
  while (size > 0) {
    const long sent = socket_send(fd, data, size);
    if (sent <= 0) {
      return false;
    }
    data += sent;
    size -= static_cast<std::size_t>(sent);
  }
  return true;
}

void respond_status(std::intptr_t fd, int status, const std::string& type, const std::string& body) {
  std::ostringstream header;
  header << "HTTP/1.0 " << status << (status == 200 ? " OK" : " Not Found") << "\r\n";
  header << "Content-Type: " << type << "\r\n";
  header << "Content-Length: " << body.size() << "\r\n";
  header << "Cache-Control: no-store\r\nConnection: close\r\n\r\n";
  const std::string head = header.str();
  if (!send_all(fd, head.data(), head.size())) {
    return;
  }
  if (!body.empty()) {
    send_all(fd, body.data(), body.size());
  }
}

bool respond_file(std::intptr_t fd, const std::filesystem::path& path) {
  std::error_code error;
  const auto size = std::filesystem::file_size(path, error);
  if (error) {
    respond_status(fd, 404, "text/plain", "not found");
    return false;
  }
  std::ifstream input(path, std::ios::binary);
  if (!input) {
    respond_status(fd, 404, "text/plain", "not found");
    return false;
  }
  std::ostringstream header;
  header << "HTTP/1.0 200 OK\r\n";
  header << "Content-Type: " << content_type(path) << "\r\n";
  header << "Content-Length: " << size << "\r\n";
  header << "Cache-Control: no-store\r\nConnection: close\r\n\r\n";
  const std::string head = header.str();
  if (!send_all(fd, head.data(), head.size())) {
    return false;
  }
  std::vector<char> buffer(kChunk);
  std::uint64_t remaining = size;
  while (remaining > 0) {
    const std::size_t want = static_cast<std::size_t>(std::min<std::uint64_t>(remaining, buffer.size()));
    input.read(buffer.data(), static_cast<std::streamsize>(want));
    const auto got = static_cast<std::size_t>(input.gcount());
    if (got == 0) {
      return false;
    }
    if (!send_all(fd, buffer.data(), got)) {
      return false;
    }
    remaining -= got;
  }
  return true;
}

std::string request_path(std::intptr_t fd) {
  std::string data;
  char buffer[1024];
  while (data.find("\r\n") == std::string::npos && data.size() < 4096) {
    const long got = socket_recv(fd, buffer, sizeof(buffer));
    if (got <= 0) {
      return {};
    }
    data.append(buffer, buffer + got);
  }
  const auto line_end = data.find("\r\n");
  if (line_end == std::string::npos) {
    return {};
  }
  const std::string line = data.substr(0, line_end);
  if (line.compare(0, 4, "GET ") != 0) {
    return {};
  }
  const auto path_end = line.find(' ', 4);
  if (path_end == std::string::npos) {
    return {};
  }
  std::string path = line.substr(4, path_end - 4);
  const auto query = path.find('?');
  if (query != std::string::npos) {
    path.resize(query);
  }
  return path;
}

void serve_client(const std::shared_ptr<HlsState>& state, std::intptr_t client) {
  if (!state->running.load(std::memory_order_acquire)) {
    socket_close(client);
    return;
  }
  socket_timeouts(client, 2000, 2000);
  const std::string raw = request_path(client);
  if (raw.empty() || raw.find("..") != std::string::npos || raw.front() != '/') {
    respond_status(client, 404, "text/plain", "not found");
    socket_close(client);
    return;
  }
  const std::filesystem::path file = state->root / raw.substr(1);
  std::error_code error;
  const auto canonical = std::filesystem::weakly_canonical(file, error);
  const auto relative = canonical.lexically_relative(state->root);
  const bool inside = !error && !relative.empty() && *relative.begin() != "..";
  if (error || !inside || !std::filesystem::is_regular_file(canonical, error)) {
    respond_status(client, 404, "text/plain", "not found");
    socket_close(client);
    return;
  }
  if (!state->running.load(std::memory_order_acquire)) {
    socket_close(client);
    return;
  }
  respond_file(client, canonical);
  socket_close(client);
}

bool try_acquire_inflight(HlsState& state) {
  int current = state.inflight.load(std::memory_order_acquire);
  while (current < HlsState::kMaxInflight) {
    if (state.inflight.compare_exchange_weak(current, current + 1, std::memory_order_acq_rel,
                                             std::memory_order_acquire)) {
      return true;
    }
  }
  return false;
}

void accept_loop(std::shared_ptr<HlsState> state) {
  while (state->running.load(std::memory_order_acquire)) {
    if (!socket_ok(state->listen_fd)) {
      break;
    }
    // Poll з таймаутом: stop() робить shutdown, але не покладаємось лише на нього.
    if (!socket_wait_readable(state->listen_fd, 200)) {
      continue;
    }
    if (!state->running.load(std::memory_order_acquire)) {
      break;
    }
    const std::intptr_t client = socket_accept(state->listen_fd);
    if (!socket_ok(client)) {
      continue;
    }
    if (!state->running.load(std::memory_order_acquire)) {
      socket_close(client);
      break;
    }
    if (!try_acquire_inflight(*state)) {
      socket_close(client);
      continue;
    }
    // Detach дозволений: lifetime клієнта = shared_ptr<HlsState>, не members HlsServer.
    std::thread([state, client] {
      serve_client(state, client);
      state->inflight.fetch_sub(1, std::memory_order_acq_rel);
    }).detach();
  }
}

int socket_local_port(std::intptr_t fd) {
  if (!socket_ok(fd)) {
    return -1;
  }
  sockaddr_storage storage {};
#if defined(_WIN32)
  int length = static_cast<int>(sizeof(storage));
  if (::getsockname(static_cast<SOCKET>(fd), reinterpret_cast<sockaddr*>(&storage), &length) != 0) {
    return -1;
  }
#else
  socklen_t length = sizeof(storage);
  if (::getsockname(static_cast<int>(fd), reinterpret_cast<sockaddr*>(&storage), &length) != 0) {
    return -1;
  }
#endif
  if (storage.ss_family == AF_INET) {
    return ntohs(reinterpret_cast<sockaddr_in*>(&storage)->sin_port);
  }
  if (storage.ss_family == AF_INET6) {
    return ntohs(reinterpret_cast<sockaddr_in6*>(&storage)->sin6_port);
  }
  return -1;
}

}  // namespace

HlsServer::~HlsServer() { stop(); }

bool HlsServer::start(const std::string& host, int port, const std::string& root, std::string& error) {
  stop();
  socket_startup();
  std::error_code fs_error;
  const auto canonical_root = std::filesystem::weakly_canonical(path_from_utf8(root), fs_error);
  if (fs_error || !std::filesystem::is_directory(canonical_root)) {
    error = "каталог HLS недоступний";
    return false;
  }
  auto state = std::make_shared<HlsState>();
  state->root = canonical_root;
  addrinfo hints {};
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_flags = AI_PASSIVE;
  addrinfo* result = nullptr;
  const std::string port_text = std::to_string(port);
  if (getaddrinfo(host.c_str(), port_text.c_str(), &hints, &result) != 0) {
    error = "не вдалося розв'язати адресу HLS-сервера";
    return false;
  }
  std::intptr_t fd = -1;
  for (addrinfo* item = result; item != nullptr; item = item->ai_next) {
    fd = socket_open(item->ai_family, item->ai_socktype, item->ai_protocol);
    if (!socket_ok(fd)) {
      continue;
    }
    socket_reuse(fd);
    if (socket_bind(fd, item) == 0 && socket_listen(fd, HlsState::kMaxInflight) == 0) {
      break;
    }
    socket_close(fd);
    fd = -1;
  }
  freeaddrinfo(result);
  if (!socket_ok(fd)) {
    error = "не вдалося відкрити порт HLS-сервера";
    return false;
  }
  state->listen_fd = fd;
  state->running.store(true, std::memory_order_release);
  state_ = state;
  thread_ = std::thread([state] { accept_loop(state); });
  return true;
}

void HlsServer::stop() {
  // Не чекаємо inflight на wrapper: клієнти тримають shared_ptr<HlsState>.
  // Не закриваємо listen до join: інакше accept/loop бачать -1 або чужий fd.
  const std::shared_ptr<HlsState> state = state_;
  if (!state) {
    return;
  }
  state->running.store(false, std::memory_order_release);
  if (socket_ok(state->listen_fd)) {
    socket_shutdown(state->listen_fd);
  }
  if (thread_.joinable()) {
    thread_.join();
  }
  if (socket_ok(state->listen_fd)) {
    socket_close(state->listen_fd);
    state->listen_fd = -1;
  }
  state_.reset();
}

int HlsServer::bound_port() const {
  if (!state_) {
    return -1;
  }
  return socket_local_port(state_->listen_fd);
}

int HlsServer::inflight_count() const {
  if (!state_) {
    return 0;
  }
  return state_->inflight.load(std::memory_order_acquire);
}

}  // namespace rtx
