#pragma once

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>

/// Decides which requests to cancel: those to a listed ad or tracker host (or a parent
/// domain of one), for the request types and pages its rule names, unless the host is an
/// exception, blocking is off or the top page's site is allowed. The list is set from a
/// background queue and read on Chromium's IO thread, so every access is locked; the list
/// itself is immutable once set (shared, never edited). While a list is loading, requests
/// wait for it (briefly: parsing takes about 100 ms), so the first pages at launch are
/// blocked like any other.
class UBBlocker {
 public:
  /// Request types, as named in the list ("host $script,image").
  enum Type : uint32_t {
    kScript = 1u << 0,
    kImage = 1u << 1,
    kStylesheet = 1u << 2,
    kXHR = 1u << 3,
    kSubdocument = 1u << 4,
    kPing = 1u << 5,
    kMedia = 1u << 6,
    kFont = 1u << 7,
    kWebSocket = 1u << 8,
    kOther = 1u << 9,
    kObject = 1u << 10,
  };

  struct Rule {
    uint32_t types = 0;  // 0: every type
    bool third_party_only = false;
  };

  struct List {
    std::unordered_map<std::string, Rule> hosts;
    std::unordered_set<std::string> exceptions;
  };

  static UBBlocker& Shared();

  /// Adds the lines of a blocklist to `list` (format: App/Resources/Blocklist/blocklist.txt,
  /// "host", "host $opts", "@@host", "# comment"). Rules for a host already in the list are
  /// merged: types are united (0 wins), third-party stays only if both have it. Lines with
  /// an unknown option are skipped.
  static void Parse(std::string_view text, List& list);

  /// A list is on its way: until SetList, ShouldBlock waits for it (at most 3 s).
  void BeginLoading();
  void SetList(std::shared_ptr<const List> list);
  void SetEnabled(bool enabled);
  void SetAllowedSites(std::unordered_set<std::string> sites);

  /// `request_host` lowercase; `site_key` is SiteKey() of the top page; `type` one Type.
  bool ShouldBlock(std::string_view request_host, const std::string& site_key, uint32_t type) const;

  /// The Type of a request, from its cef_resource_type_t and URL scheme.
  static uint32_t TypeOf(int resource_type, std::string_view scheme);

  /// The site key of a URL: its host, lowercased, without a leading "www." (empty if it
  /// has none). Must match ContentBlocking.siteKey(forURL:) in UsunCore.
  static std::string SiteKey(const std::string& url);

 private:
  UBBlocker() = default;
  mutable std::mutex mutex_;
  mutable std::condition_variable loaded_;
  bool loading_ = false;
  std::shared_ptr<const List> list_ = std::make_shared<const List>();
  std::unordered_set<std::string> allowed_sites_;
  bool enabled_ = true;
};
