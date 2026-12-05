#include "profile.hpp"

#include "json_mini.hpp"

#include <fstream>
#include <sstream>
#include <system_error>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif

namespace rtx {
namespace {

bool secret_parameter(const std::string& key) {
  return key == "passphrase" || key == "password" || key == "secret" || key == "token";
}

bool flush_path(const std::filesystem::path& path) {
#ifdef _WIN32
  const HANDLE handle =
      CreateFileW(path.c_str(), GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                  OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  const BOOL ok = FlushFileBuffers(handle);
  CloseHandle(handle);
  return ok != 0;
#else
  const int fd = ::open(path.c_str(), O_RDWR);
  if (fd < 0) {
    return false;
  }
  const int ok = ::fsync(fd);
  ::close(fd);
  return ok == 0;
#endif
}

std::string params_json(const std::vector<std::pair<std::string, std::string>>& params) {
  std::ostringstream out;
  out << '[';
  for (std::size_t i = 0; i < params.size(); ++i) {
    if (i != 0) {
      out << ',';
    }
    out << '"' << json_escape(params[i].first + "=" + params[i].second) << '"';
  }
  out << ']';
  return out.str();
}

void read_params(const Json& json, std::vector<std::pair<std::string, std::string>>& params) {
  const Json* node = json.find("params");
  if (node == nullptr || node->kind != Json::Kind::Array) {
    return;
  }
  for (const Json& item : node->array) {
    const auto split = item.text.find('=');
    if (item.kind == Json::Kind::String && split != std::string::npos && split > 0) {
      params.emplace_back(item.text.substr(0, split), item.text.substr(split + 1));
    }
  }
}

std::string endpoint_json(const ProfileEndpoint& endpoint) {
  std::ostringstream out;
  out << "{\"protocol\":\"" << json_escape(endpoint.protocol) << "\",\"role\":\"" << json_escape(endpoint.role)
      << "\",\"url\":\"" << json_escape(endpoint.url) << "\",\"remote_host\":\"" << json_escape(endpoint.remote_host)
      << "\",\"remote_port\":" << endpoint.remote_port << ",\"local_host\":\"" << json_escape(endpoint.local_host)
      << "\",\"local_port\":" << endpoint.local_port << ",\"path\":\"" << json_escape(endpoint.path)
      << "\",\"payload\":\"" << json_escape(endpoint.payload) << "\",\"directory\":\""
      << json_escape(endpoint.directory) << "\",\"app\":\"" << json_escape(endpoint.app) << "\",\"playpath\":\""
      << json_escape(endpoint.playpath) << "\",\"sdp\":\"" << json_escape(endpoint.sdp)
      << "\",\"rtp_port_min\":" << endpoint.rtp_port_min << ",\"rtp_port_max\":" << endpoint.rtp_port_max
      << ",\"rtcp_port\":" << endpoint.rtcp_port << ",\"params\":" << params_json(endpoint.params)
      << ",\"credential_id\":\"" << json_escape(endpoint.credential_id) << "\"}";
  return out.str();
}

ProfileEndpoint endpoint_from_json(const Json& json) {
  ProfileEndpoint endpoint;
  endpoint.protocol = json.text_or("protocol", {});
  endpoint.role = json.text_or("role", {});
  endpoint.url = json.text_or("url", {});
  endpoint.remote_host = json.text_or("remote_host", {});
  endpoint.remote_port = json.int_or("remote_port", -1);
  endpoint.local_host = json.text_or("local_host", {});
  endpoint.local_port = json.int_or("local_port", -1);
  endpoint.path = json.text_or("path", {});
  endpoint.payload = json.text_or("payload", {});
  endpoint.directory = json.text_or("directory", {});
  endpoint.credential_id = json.text_or("credential_id", {});
  endpoint.app = json.text_or("app", {});
  endpoint.playpath = json.text_or("playpath", {});
  endpoint.sdp = json.text_or("sdp", {});
  endpoint.rtp_port_min = json.int_or("rtp_port_min", -1);
  endpoint.rtp_port_max = json.int_or("rtp_port_max", -1);
  endpoint.rtcp_port = json.int_or("rtcp_port", -1);
  read_params(json, endpoint.params);
  return endpoint;
}

void copy_endpoint(const ProfileEndpoint& profile, Endpoint& endpoint) {
  endpoint.protocol = profile.protocol;
  endpoint.role = profile.role;
  endpoint.url = profile.url;
  endpoint.remote_host = profile.remote_host;
  endpoint.remote_port = profile.remote_port;
  endpoint.local_host = profile.local_host;
  endpoint.local_port = profile.local_port;
  endpoint.path = profile.path;
  endpoint.payload = profile.payload;
  endpoint.directory = profile.directory;
  endpoint.app = profile.app;
  endpoint.playpath = profile.playpath;
  endpoint.sdp = profile.sdp;
  endpoint.rtp_port_min = profile.rtp_port_min;
  endpoint.rtp_port_max = profile.rtp_port_max;
  endpoint.rtcp_port = profile.rtcp_port;
  endpoint.params = profile.params;
}

ProfileEndpoint capture_endpoint(const Endpoint& endpoint) {
  ProfileEndpoint profile;
  profile.protocol = endpoint.protocol;
  profile.role = endpoint.role;
  profile.url = endpoint.url;
  profile.remote_host = endpoint.remote_host;
  profile.remote_port = endpoint.remote_port;
  profile.local_host = endpoint.local_host;
  profile.local_port = endpoint.local_port;
  profile.path = endpoint.path;
  profile.payload = endpoint.payload;
  profile.directory = endpoint.directory;
  profile.app = endpoint.app;
  profile.playpath = endpoint.playpath;
  profile.sdp = endpoint.sdp;
  profile.rtp_port_min = endpoint.rtp_port_min;
  profile.rtp_port_max = endpoint.rtp_port_max;
  profile.rtcp_port = endpoint.rtcp_port;
  profile.params = endpoint.params;
  return profile;
}

bool atomic_write(const std::filesystem::path& path, const std::string& body, std::string& error) {
  std::filesystem::path temporary = path;
  temporary += ".tmp";
  {
    std::ofstream file(temporary, std::ios::trunc);
    if (!file) {
      error = "не вдалося записати тимчасовий профіль";
      return false;
    }
    file << body;
    file.flush();
    if (!file) {
      error = "запис профілю перервано";
      std::filesystem::remove(temporary);
      return false;
    }
  }
  flush_path(temporary);
#ifdef _WIN32
  // Microsoft CRT: std::rename не замінює вже наявний файл призначення.
  const BOOL replaced = MoveFileExW(temporary.c_str(), path.c_str(),
                                    MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
  if (replaced == 0) {
    std::error_code ignored;
    std::filesystem::remove(temporary, ignored);
    error = "не вдалося замінити файл профілю";
    return false;
  }
#else
  std::error_code failure;
  std::filesystem::rename(temporary, path, failure);
  if (failure) {
    std::filesystem::remove(temporary, failure);
    error = "не вдалося замінити файл профілю";
    return false;
  }
#endif
  flush_path(path);
  error.clear();
  return true;
}

}  // namespace

UrlSecret split_url_secret(const std::string& url) {
  UrlSecret result;
  result.url = url;
  const auto scheme = url.find("://");
  if (scheme == std::string::npos) {
    return result;
  }
  const std::size_t authority = scheme + 3;
  const auto boundary = url.find_first_of("/?", authority);
  const auto at = url.find('@', authority);
  if (at != std::string::npos && (boundary == std::string::npos || at < boundary)) {
    result.has_userinfo = true;
    const std::string userinfo = url.substr(authority, at - authority);
    const auto colon = userinfo.find(':');
    if (colon == std::string::npos) {
      result.user = userinfo;
    } else {
      result.user = userinfo.substr(0, colon);
      result.password = userinfo.substr(colon + 1);
      result.has_password = true;
    }
    result.url = url.substr(0, authority) + url.substr(at + 1);
  }
  const auto query = result.url.find('?');
  if (query == std::string::npos) {
    return result;
  }
  const std::string base = result.url.substr(0, query);
  std::string kept;
  std::size_t start = query + 1;
  while (start <= result.url.size()) {
    const auto amp = result.url.find('&', start);
    const auto end = amp == std::string::npos ? result.url.size() : amp;
    const std::string piece = result.url.substr(start, end - start);
    const auto eq = piece.find('=');
    const std::string key = eq == std::string::npos ? piece : piece.substr(0, eq);
    const std::string value = eq == std::string::npos ? std::string{} : piece.substr(eq + 1);
    if (secret_parameter(key)) {
      result.query_secrets.emplace_back(key, value);
    } else if (!piece.empty()) {
      if (!kept.empty()) {
        kept += '&';
      }
      kept += piece;
    }
    if (amp == std::string::npos) {
      break;
    }
    start = amp + 1;
  }
  result.url = kept.empty() ? base : base + "?" + kept;
  return result;
}

std::string profile_json(const Profile& profile) {
  std::ostringstream out;
  out << "{\"schema\":" << profile.schema << ",\"name\":\"" << json_escape(profile.name) << "\",\"gpu_uuid\":\""
      << json_escape(profile.gpu_uuid) << "\",\"scale\":" << profile.scale
      << ",\"quality_auto\":" << (profile.quality_auto ? "true" : "false") << ",\"quality\":" << profile.quality
      << ",\"bitrate\":" << profile.bitrate << ",\"codec\":\"" << json_escape(profile.codec)
      << "\",\"input\":" << endpoint_json(profile.input) << ",\"output\":" << endpoint_json(profile.output) << "}";
  return out.str();
}

bool parse_profile(const std::string& text, Profile& profile, std::string& error) {
  Json json;
  if (!parse_json(text, json, error)) {
    return false;
  }
  if (json.kind != Json::Kind::Object) {
    error = "профіль має бути об'єктом JSON";
    return false;
  }
  if (json.int_or("schema", 0) != kProfileSchema) {
    error = "непідтримувана версія схеми профілю";
    return false;
  }
  profile.schema = kProfileSchema;
  profile.name = json.text_or("name", {});
  profile.gpu_uuid = json.text_or("gpu_uuid", {});
  profile.scale = json.int_or("scale", 2);
  profile.quality_auto = json.bool_or("quality_auto", true);
  profile.quality = json.int_or("quality", 2);
  profile.bitrate = json.i64_or("bitrate", 0);
  profile.codec = json.text_or("codec", "h264");
  if (const Json* input = json.find("input")) {
    profile.input = endpoint_from_json(*input);
  }
  if (const Json* output = json.find("output")) {
    profile.output = endpoint_from_json(*output);
  }
  error.clear();
  return true;
}

bool save_profile_file(const std::filesystem::path& path, const Profile& profile, std::string& error) {
  if (path.has_parent_path()) {
    std::error_code failure;
    std::filesystem::create_directories(path.parent_path(), failure);
  }
  return atomic_write(path, profile_json(profile) + "\n", error);
}

bool load_profile_file(const std::filesystem::path& path, Profile& profile, std::string& error) {
  std::ifstream file(path);
  if (!file) {
    error = "профіль не відкрито";
    return false;
  }
  std::ostringstream body;
  body << file.rdbuf();
  return parse_profile(body.str(), profile, error);
}

std::string password_access_error(const std::string& url,
                                 const std::vector<std::pair<std::string, std::string>>& params,
                                 const std::string& credential_id) {
  const UrlSecret parts = split_url_secret(url);
  if (!credential_id.empty() || parts.has_secret()) {
    return "утиліта приймає лише адресу і порт";
  }
  for (const auto& param : params) {
    if (secret_parameter(param.first)) {
      return "утиліта приймає лише адресу і порт";
    }
  }
  return {};
}

std::string password_access_error(const Profile& profile) {
  const std::string input = password_access_error(profile.input.url, profile.input.params, profile.input.credential_id);
  if (!input.empty()) {
    return input;
  }
  return password_access_error(profile.output.url, profile.output.params, profile.output.credential_id);
}

void apply_profile(const Profile& profile, Settings& settings) {
  settings.gpu_uuid = profile.gpu_uuid;
  settings.scale = profile.scale;
  settings.quality_auto = profile.quality_auto;
  settings.quality = profile.quality;
  settings.bitrate = profile.bitrate;
  settings.codec = profile.codec;
  copy_endpoint(profile.input, settings.input);
  copy_endpoint(profile.output, settings.output);
}

Profile profile_from_settings(const Settings& settings, const std::string& name, const std::string& gpu_uuid) {
  Profile profile;
  profile.name = name;
  profile.gpu_uuid = gpu_uuid.empty() ? settings.gpu_uuid : gpu_uuid;
  profile.scale = settings.scale;
  profile.quality_auto = settings.quality_auto;
  profile.quality = settings.quality;
  profile.bitrate = settings.bitrate;
  profile.codec = settings.codec;
  profile.input = capture_endpoint(settings.input);
  profile.output = capture_endpoint(settings.output);
  return profile;
}

}  // namespace rtx
