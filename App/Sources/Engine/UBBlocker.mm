#include "UBBlocker.h"

#include <algorithm>
#include <cctype>

#include "include/cef_parser.h"

namespace {

std::string_view Trim(std::string_view s) {
  while (!s.empty() && std::isspace(static_cast<unsigned char>(s.front()))) s.remove_prefix(1);
  while (!s.empty() && std::isspace(static_cast<unsigned char>(s.back()))) s.remove_suffix(1);
  return s;
}

std::string Lowercase(std::string_view s) {
  std::string result(s);
  std::transform(result.begin(), result.end(), result.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return result;
}

/// The Type bit for an option name: 0 for "third-party", kUnknown if it isn't one.
constexpr uint32_t kUnknown = ~0u;
uint32_t OptionBit(std::string_view option) {
  if (option == "third-party") return 0;
  if (option == "script") return UBBlocker::kScript;
  if (option == "image") return UBBlocker::kImage;
  if (option == "stylesheet") return UBBlocker::kStylesheet;
  if (option == "xmlhttprequest") return UBBlocker::kXHR;
  if (option == "subdocument") return UBBlocker::kSubdocument;
  if (option == "ping") return UBBlocker::kPing;
  if (option == "media") return UBBlocker::kMedia;
  if (option == "font") return UBBlocker::kFont;
  if (option == "websocket") return UBBlocker::kWebSocket;
  if (option == "other") return UBBlocker::kOther;
  if (option == "object") return UBBlocker::kObject;
  return kUnknown;
}

void ParseLine(std::string_view line, UBBlocker::List& list) {
  line = Trim(line);
  if (line.empty() || line.front() == '#') return;
  if (line.starts_with("@@")) {
    std::string host = Lowercase(Trim(line.substr(2)));
    if (!host.empty()) list.exceptions.insert(std::move(host));
    return;
  }
  UBBlocker::Rule rule;
  const size_t space = line.find_first_of(" \t");
  std::string host = Lowercase(line.substr(0, space));
  if (space != std::string_view::npos) {
    std::string_view opts = Trim(line.substr(space));
    if (opts.starts_with('$')) opts.remove_prefix(1);
    while (!opts.empty()) {
      const size_t comma = opts.find(',');
      const std::string option = Lowercase(Trim(opts.substr(0, comma)));
      opts = comma == std::string_view::npos ? std::string_view() : opts.substr(comma + 1);
      const uint32_t bit = OptionBit(option);
      if (bit == kUnknown) return;  // an option we don't understand: skip the rule
      if (option == "third-party") {
        rule.third_party_only = true;
      } else {
        rule.types |= bit;
      }
    }
  }
  if (host.empty()) return;
  auto [it, inserted] = list.hosts.try_emplace(std::move(host), rule);
  if (!inserted) {
    UBBlocker::Rule& existing = it->second;
    existing.types = (existing.types == 0 || rule.types == 0) ? 0 : (existing.types | rule.types);
    existing.third_party_only = existing.third_party_only && rule.third_party_only;
  }
}

}  // namespace

UBBlocker& UBBlocker::Shared() {
  static UBBlocker* blocker = new UBBlocker();  // never destroyed: used until exit
  return *blocker;
}

void UBBlocker::Parse(std::string_view text, List& list) {
  while (!text.empty()) {
    const size_t end = text.find('\n');
    ParseLine(text.substr(0, end), list);
    if (end == std::string_view::npos) break;
    text.remove_prefix(end + 1);
  }
}

void UBBlocker::BeginLoading() {
  std::lock_guard<std::mutex> lock(mutex_);
  loading_ = true;
}

void UBBlocker::SetList(std::shared_ptr<const List> list) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    list_ = std::move(list);
    loading_ = false;
  }
  loaded_.notify_all();
}

void UBBlocker::SetEnabled(bool enabled) {
  std::lock_guard<std::mutex> lock(mutex_);
  enabled_ = enabled;
}

void UBBlocker::SetAllowedSites(std::unordered_set<std::string> sites) {
  std::lock_guard<std::mutex> lock(mutex_);
  allowed_sites_ = std::move(sites);
}

std::string UBBlocker::SiteKey(const std::string& url) {
  CefURLParts parts;
  if (url.empty() || !CefParseURL(url, parts)) {
    return std::string();
  }
  std::string host = Lowercase(CefString(&parts.host).ToString());
  if (host.rfind("www.", 0) == 0) {
    host.erase(0, 4);
  }
  return host;
}

uint32_t UBBlocker::TypeOf(int resource_type, std::string_view scheme) {
  if (scheme == "ws" || scheme == "wss") return kWebSocket;
  switch (resource_type) {
    case RT_SCRIPT: return kScript;
    case RT_IMAGE:
    case RT_FAVICON: return kImage;
    case RT_STYLESHEET: return kStylesheet;
    case RT_XHR: return kXHR;
    case RT_SUB_FRAME: return kSubdocument;
    case RT_PING:
    case RT_CSP_REPORT: return kPing;
    case RT_MEDIA: return kMedia;
    case RT_FONT_RESOURCE: return kFont;
    case RT_OBJECT:
    case RT_PLUGIN_RESOURCE: return kObject;
    default: return kOther;
  }
}

bool UBBlocker::ShouldBlock(std::string_view request_host, const std::string& site_key,
                            uint32_t type) const {
  std::shared_ptr<const List> list;
  {
    std::unique_lock<std::mutex> lock(mutex_);
    if (loading_) {
      loaded_.wait_for(lock, std::chrono::seconds(3), [this] { return !loading_; });
    }
    if (!enabled_ || list_->hosts.empty()) {
      return false;
    }
    if (!allowed_sites_.empty() && allowed_sites_.contains(site_key)) {
      return false;
    }
    list = list_;
  }
  if (request_host.ends_with('.')) {
    request_host.remove_suffix(1);
  }
  // "a.b.example.com", then "b.example.com", then "example.com" (never the bare TLD).
  std::string_view host = request_host;
  while (host.find('.') != std::string_view::npos) {
    const std::string suffix(host);
    if (list->exceptions.contains(suffix)) {
      return false;
    }
    if (auto it = list->hosts.find(suffix); it != list->hosts.end()) {
      const Rule& rule = it->second;
      const bool type_matches = rule.types == 0 || (rule.types & type) != 0;
      const bool party_matches =
          !rule.third_party_only ||
          (site_key != suffix && !(site_key.size() > suffix.size() &&
                                   site_key.ends_with(suffix) &&
                                   site_key[site_key.size() - suffix.size() - 1] == '.'));
      if (type_matches && party_matches) {
        return true;
      }
    }
    host.remove_prefix(host.find('.') + 1);
  }
  return false;
}
