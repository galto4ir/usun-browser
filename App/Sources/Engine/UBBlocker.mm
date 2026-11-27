#include "UBBlocker.h"

#include <algorithm>
#include <cctype>
#include <string_view>

#include "include/cef_parser.h"

UBBlocker& UBBlocker::Shared() {
  static UBBlocker* blocker = new UBBlocker();  // never destroyed: used until exit
  return *blocker;
}

void UBBlocker::SetHosts(std::unordered_set<std::string> hosts) {
  auto shared = std::make_shared<const std::unordered_set<std::string>>(std::move(hosts));
  std::lock_guard<std::mutex> lock(mutex_);
  hosts_ = std::move(shared);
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
  std::string host = CefString(&parts.host).ToString();
  std::transform(host.begin(), host.end(), host.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  if (host.rfind("www.", 0) == 0) {
    host.erase(0, 4);
  }
  return host;
}

bool UBBlocker::ShouldBlock(const std::string& request_host, const std::string& site_url) const {
  std::shared_ptr<const std::unordered_set<std::string>> hosts;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!enabled_ || hosts_->empty()) {
      return false;
    }
    if (!allowed_sites_.empty() && allowed_sites_.contains(SiteKey(site_url))) {
      return false;
    }
    hosts = hosts_;
  }
  // "a.b.example.com", then "b.example.com", then "example.com" (never the bare TLD).
  std::string_view host(request_host);
  while (host.find('.') != std::string_view::npos) {
    if (hosts->contains(std::string(host))) {
      return true;
    }
    host.remove_prefix(host.find('.') + 1);
  }
  return false;
}
