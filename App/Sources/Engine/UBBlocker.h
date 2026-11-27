#pragma once

#include <memory>
#include <mutex>
#include <string>
#include <unordered_set>

/// Decides which requests to cancel: those to a listed ad or tracker host (or a parent
/// domain of one), unless blocking is off or the top page's site is allowed. Lists are
/// set on the main thread and read on Chromium's IO thread, so every access is locked;
/// the host set itself is immutable once set (shared, never edited).
class UBBlocker {
 public:
  static UBBlocker& Shared();

  void SetHosts(std::unordered_set<std::string> hosts);
  void SetEnabled(bool enabled);
  void SetAllowedSites(std::unordered_set<std::string> sites);

  /// `request_host` lowercase; `site_url` is the top page's URL (or the initiator).
  bool ShouldBlock(const std::string& request_host, const std::string& site_url) const;

  /// The site key of a URL: its host, lowercased, without a leading "www." (empty if it
  /// has none). Must match ContentBlocking.siteKey(forURL:) in UsunCore.
  static std::string SiteKey(const std::string& url);

 private:
  UBBlocker() = default;
  mutable std::mutex mutex_;
  std::shared_ptr<const std::unordered_set<std::string>> hosts_ =
      std::make_shared<const std::unordered_set<std::string>>();
  std::unordered_set<std::string> allowed_sites_;
  bool enabled_ = true;
};
