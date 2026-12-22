#pragma once

#include <string>

#include "include/cef_parser.h"

/// "scheme://host[:port]" of an http or https address, as LoginOrigin.of (UsunCore) writes
/// it; empty for anything else. Shared by the app and the renderer helper: both check it
/// before a password goes into a page.
inline std::string UBLoginOriginOf(const CefString& url) {
  CefURLParts parts;
  if (!CefParseURL(url, parts)) {
    return std::string();
  }
  const std::string scheme = CefString(&parts.scheme).ToString();
  const std::string host = CefString(&parts.host).ToString();
  const std::string port = CefString(&parts.port).ToString();
  if ((scheme != "https" && scheme != "http") || host.empty()) {
    return std::string();
  }
  const bool standard = port.empty() || port == (scheme == "https" ? "443" : "80");
  return scheme + "://" + host + (standard ? "" : ":" + port);
}
