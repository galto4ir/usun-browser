#import "UBDevToolsClient.h"
#import "../../Helper/UBDevToolsIPC.h"
#import "UBEngine+Internal.h"
#import "UBStrings.h"
#import "UBTab+Internal.h"
#import "UBTabClient.h"

#include <cstdlib>

#include "include/cef_parser.h"
#include "include/cef_request_context.h"

namespace {

/// The frontend. can_dock=true turns on its "Dock side" buttons and ⇧⌘D; without a
/// targetType it inspects the page target, which is what SendDevToolsMessage talks to.
constexpr char kFrontendURL[] = "devtools://devtools/bundled/devtools_app.html?can_dock=true";

/// Where Chromium keeps DevTools settings in the profile: unsynced ones, and the ones the
/// frontend registers as synced (we never sync). Shared with Chromium's DevTools window.
constexpr char kPrefs[] = "devtools.preferences";
constexpr char kSyncedPrefs[] = "devtools.synced_preferences_sync_disabled";
constexpr char kDockStatePref[] = "currentDockState";

/// Our own protocol calls (inspect element) use ids far above the frontend's, and their
/// replies are not passed on to it.
constexpr int kOwnIdBase = 1 << 30;

CefRefPtr<CefValue> StringValue(const std::string& string) {
  CefRefPtr<CefValue> value = CefValue::Create();
  value->SetString(string);
  return value;
}

std::string ToJSON(CefRefPtr<CefValue> value) {
  return CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString();
}

/// A number of an embedder message's dictionary (JSON writes whole numbers as integers);
/// 0 if it is missing.
double Number(CefRefPtr<CefDictionaryValue> values, const char* key) {
  switch (values->GetType(key)) {
    case VTYPE_INT:
      return values->GetInt(key);
    case VTYPE_DOUBLE:
      return values->GetDouble(key);
    default:
      return 0;
  }
}

/// The id of a protocol reply ({"id":123,...}), read without parsing the whole message
/// (some are megabytes); 0 for events.
int MessageID(const char* message, size_t size) {
  static constexpr char kPrefix[] = "{\"id\":";
  const size_t prefix = sizeof(kPrefix) - 1;
  if (size <= prefix || std::strncmp(message, kPrefix, prefix) != 0) {
    return 0;
  }
  return (int)std::strtol(message + prefix, nullptr, 10);
}

}  // namespace

UBDevToolsClient::UBDevToolsClient(UBTab* tab, CefRefPtr<CefBrowser> inspected)
    : tab_(tab), inspected_(inspected) {}

bool UBDevToolsClient::Create(NSView* parent, UBDevToolsDock dock) {
  // The frontend reads its dock state from the preferences when it starts.
  const std::string state = ToJSON(StringValue(DockName(dock)));
  SetPreference(kDockStatePref, &state);

  CefWindowInfo window_info;
  const NSRect bounds = parent.bounds;
  window_info.SetAsChild((__bridge void*)parent,
                         CefRect(0, 0, (int)NSWidth(bounds), (int)NSHeight(bounds)));
  CefBrowserSettings settings;
  CefRefPtr<CefDictionaryValue> extra_info = CefDictionaryValue::Create();
  extra_info->SetBool(UB_DEVTOOLS_EXTRA_INFO_KEY, true);
  // The inspected tab's request context: DevTools stays inside that profile.
  return CefBrowserHost::CreateBrowser(window_info, this, kFrontendURL, settings, extra_info,
                                       inspected_->GetHost()->GetRequestContext());
}

#pragma mark - Life span

bool UBDevToolsClient::OnBeforePopup(CefRefPtr<CefBrowser> browser,
                                     CefRefPtr<CefFrame> frame,
                                     int popup_id,
                                     const CefString& target_url,
                                     const CefString& target_frame_name,
                                     WindowOpenDisposition target_disposition,
                                     bool user_gesture,
                                     const CefPopupFeatures& popupFeatures,
                                     CefWindowInfo& windowInfo,
                                     CefRefPtr<CefClient>& client,
                                     CefBrowserSettings& settings,
                                     CefRefPtr<CefDictionaryValue>& extra_info,
                                     bool* no_javascript_access) {
  // A link the user clicked in DevTools (e.g. a resource's URL) opens as a new tab next
  // to the inspected one, in the same profile; never as a native popup window.
  if (user_gesture && UBIsAllowedPopupURL(target_url)) {
    NSString* url = ToNSString(target_url);
    UBTab* tab = tab_;
    dispatch_async(dispatch_get_main_queue(), ^{
      [tab popupRequestedWithURL:url background:NO];
    });
  }
  return true;  // cancel the native popup
}

void UBDevToolsClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  if (browser_id_ != 0) {
    return;  // already serving a browser; ignore any other
  }
  browser_id_ = browser->GetIdentifier();
  browser_ = browser;
  // Normally still registered; not if its tab closed first and gave up on it. A browser
  // that exists must be waited for on quit either way.
  [UBEngine devToolsDidOpen:this];
  UBTab* tab = tab_;
  if (!tab || tab.isClosed || !inspected_ || abandoned_) {
    // Its tab is gone already, or closed DevTools before they existed.
    dispatch_async(dispatch_get_main_queue(), ^{
      browser->GetHost()->CloseBrowser(true);
    });
    return;
  }
  protocol_registration_ = inspected_->GetHost()->AddDevToolsMessageObserver(this);
  [tab devToolsCreated];
}

bool UBDevToolsClient::DoClose(CefRefPtr<CefBrowser> browser) {
  // Returning false would make CEF send performClose: to the whole NSWindow. Returning true
  // alone cancels the close: it completes only when the browser's view goes, so remove it
  // on the next run-loop turn (not inside CEF's callback). The block keeps the view alive.
  NSView* view = (__bridge NSView*)browser->GetHost()->GetWindowHandle();
  dispatch_async(dispatch_get_main_queue(), ^{
    [view removeFromSuperview];
  });
  return true;
}

void UBDevToolsClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  if (browser->GetIdentifier() != browser_id_) {
    return;
  }
  browser_ = nullptr;
  protocol_registration_ = nullptr;  // detaches from the page (and breaks the cycle)
  inspected_ = nullptr;
  [tab_ devToolsClosed:this];
  Unregister();  // last: this may release the client
}

void UBDevToolsClient::Close() {
  if (browser_) {
    browser_->GetHost()->CloseBrowser(true);
  }
}

void UBDevToolsClient::ReleaseEngineObjects() {
  protocol_registration_ = nullptr;
  browser_ = nullptr;
  inspected_ = nullptr;
}

void UBDevToolsClient::Unregister() {
  [UBEngine devToolsDidClose:this];
}

void UBDevToolsClient::Focus() {
  if (browser_) {
    browser_->GetHost()->SetFocus(true);
  }
}

bool UBDevToolsClient::OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                                      CefRefPtr<CefFrame> frame,
                                      CefRefPtr<CefRequest> request,
                                      bool user_gesture,
                                      bool is_redirect) {
  const std::string url = request->GetURL().ToString();
  if (!frame->IsMain() || url.rfind(UB_DEVTOOLS_FRONTEND_ORIGIN, 0) == 0) {
    return false;  // DevTools itself (or one of its frames, e.g. a preview)
  }
  // Anything else (a link dropped on DevTools...) opens as a tab instead.
  if (user_gesture && UBIsAllowedPopupURL(url)) {
    NSString* target = ToNSString(url);
    UBTab* tab = tab_;
    dispatch_async(dispatch_get_main_queue(), ^{
      [tab popupRequestedWithURL:target background:NO];
    });
  }
  return true;
}

#pragma mark - Dock state

const char* UBDevToolsClient::DockName(UBDevToolsDock dock) {
  switch (dock) {
    case UBDevToolsDockRight:
      return "right";
    case UBDevToolsDockBottom:
      return "bottom";
    case UBDevToolsDockLeft:
      return "left";
    case UBDevToolsDockUndocked:
      return "undocked";
  }
  return "right";
}

bool UBDevToolsClient::DockFromName(const std::string& name, UBDevToolsDock* dock) {
  for (UBDevToolsDock candidate : {UBDevToolsDockRight, UBDevToolsDockBottom,
                                   UBDevToolsDockLeft, UBDevToolsDockUndocked}) {
    if (name == DockName(candidate)) {
      *dock = candidate;
      return true;
    }
  }
  return false;
}

void UBDevToolsClient::SetFrontendDock(UBDevToolsDock dock) {
  const std::string state = ToJSON(StringValue(DockName(dock)));
  SetPreference(kDockStatePref, &state);
  if (!browser_ || !frontend_loaded_) {
    return;  // it reads the preference when it starts
  }
  // The frontend keeps its settings in memory: change its dock setting there as well. Its
  // DockController listens to that setting (and stores it back, unchanged).
  std::string script =
      "import('devtools://devtools/bundled/core/common/common.js').then(common => {"
      "  common.Settings.Settings.instance().createSetting('currentDockState', 'right').set('";
  script += DockName(dock);
  script += "');}).catch(error => console.error('Usun: dock state', error));";
  browser_->GetMainFrame()->ExecuteJavaScript(script, kFrontendURL, 0);
}

void UBDevToolsClient::ChooseDockInFrontend(UBDevToolsDock dock) {
  if (!browser_) {
    return;
  }
  // What the frontend's Dock side buttons call.
  std::string script =
      "import('devtools://devtools/bundled/ui/legacy/legacy.js').then(ui => {"
      "  ui.DockController.DockController.instance().setDockSide('";
  script += DockName(dock);
  script += "');}).catch(error => console.error('Usun: dock side', error));";
  browser_->GetMainFrame()->ExecuteJavaScript(script, kFrontendURL, 0);
}

void UBDevToolsClient::ClickCloseButton() {
  if (!browser_) {
    return;
  }
  // The button is inside nested shadow roots: look through all of them.
  browser_->GetMainFrame()->ExecuteJavaScript(
      "(function() {"
      "  const find = (root) => {"
      "    for (const element of root.querySelectorAll('*')) {"
      "      if (element.getAttribute('aria-label') === 'Close') return element;"
      "      const inner = element.shadowRoot && find(element.shadowRoot);"
      "      if (inner) return inner;"
      "    }"
      "    return null;"
      "  };"
      "  const button = find(document);"
      "  if (button) button.click(); else console.error('Usun: no close button in DevTools');"
      "})()",
      kFrontendURL, 0);
}

#pragma mark - Embedder messages (from UBRendererApp)

bool UBDevToolsClient::OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                                CefRefPtr<CefFrame> frame,
                                                CefProcessId source_process,
                                                CefRefPtr<CefProcessMessage> message) {
  if (browser->GetIdentifier() != browser_id_ || !frame->IsMain() ||
      message->GetName() != UB_DEVTOOLS_EMBEDDER_MESSAGE) {
    return false;
  }
  HandleEmbedderMessage(message->GetArgumentList()->GetString(0).ToString());
  return true;
}

void UBDevToolsClient::HandleEmbedderMessage(const std::string& json) {
  CefRefPtr<CefValue> parsed = CefParseJSON(json, JSON_PARSER_RFC);
  if (!parsed || parsed->GetType() != VTYPE_DICTIONARY) {
    return;
  }
  CefRefPtr<CefDictionaryValue> message = parsed->GetDictionary();
  const int id = message->GetInt("id");
  const std::string method = message->GetString("method").ToString();
  CefRefPtr<CefListValue> params =
      message->GetType("params") == VTYPE_LIST ? message->GetList("params") : CefListValue::Create();
  auto stringParam = [&](size_t index) {
    return params->GetSize() > index && params->GetType(index) == VTYPE_STRING
               ? params->GetString(index).ToString()
               : std::string();
  };
  UBTab* tab = tab_;
  CefRefPtr<CefValue> result;  // what the frontend's callback gets (null if none)

  if (method == "dispatchProtocolMessage") {
    const std::string protocol = stringParam(0);
    if (inspected_ && !protocol.empty()) {
      inspected_->GetHost()->SendDevToolsMessage(protocol.data(), protocol.size());
      if (!overlay_ready_ && protocol.find("\"method\":\"Overlay.enable\"") != std::string::npos) {
        // The frontend's OverlayModel exists now: it can take an inspect request.
        overlay_ready_ = true;
        MaybeInspectPendingPoint();
      }
    }
  } else if (method == "loadCompleted") {
    frontend_loaded_ = true;
    // Its own menus (a native menu would need AppKit work for every item).
    CefRefPtr<CefListValue> arguments = CefListValue::Create();
    arguments->SetBool(0, true);
    CallFrontend("setUseSoftMenu", arguments);
  } else if (method == "getPreferences") {
    CefRefPtr<CefDictionaryValue> all = Preferences(kPrefs);
    CefRefPtr<CefDictionaryValue> synced = Preferences(kSyncedPrefs);
    CefDictionaryValue::KeyList keys;
    synced->GetKeys(keys);
    for (const auto& key : keys) {
      all->SetValue(key, synced->GetValue(key));
    }
    result = CefValue::Create();
    result->SetDictionary(all);
  } else if (method == "getPreference") {
    const std::string name = stringParam(0);
    CefRefPtr<CefDictionaryValue> values = Preferences(synced_prefs_.contains(name) ? kSyncedPrefs : kPrefs);
    if (values->HasKey(name)) {
      result = values->GetValue(name);
    }
  } else if (method == "setPreference") {
    const std::string name = stringParam(0);
    const std::string value = stringParam(1);
    if (!name.empty()) {
      SetPreference(name, &value);
    }
    if (name == kDockStatePref) {
      // The frontend's "Dock side" buttons or its ⇧⌘D: move DevTools there.
      CefRefPtr<CefValue> state = CefParseJSON(value, JSON_PARSER_RFC);
      UBDevToolsDock dock = UBDevToolsDockRight;
      if (state && state->GetType() == VTYPE_STRING && DockFromName(state->GetString().ToString(), &dock)) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [tab devToolsFrontendChoseDock:dock];
        });
      }
    }
  } else if (method == "removePreference") {
    const std::string name = stringParam(0);
    if (!name.empty()) {
      SetPreference(name, nullptr);
    }
  } else if (method == "clearPreferences") {
    StorePreferences(kPrefs, CefDictionaryValue::Create());
    StorePreferences(kSyncedPrefs, CefDictionaryValue::Create());
  } else if (method == "registerPreference") {
    // [name, {synced: bool}]
    if (params->GetSize() > 1 && params->GetType(1) == VTYPE_DICTIONARY &&
        params->GetDictionary(1)->GetBool("synced")) {
      synced_prefs_.insert(stringParam(0));
    }
  } else if (method == "getSyncInformation") {
    CefRefPtr<CefDictionaryValue> info = CefDictionaryValue::Create();
    info->SetBool("isSyncActive", false);
    info->SetBool("arePreferencesSynced", false);
    result = CefValue::Create();
    result->SetDictionary(info);
  } else if (method == "getHostConfig") {
    result = CefValue::Create();
    result->SetDictionary(CefDictionaryValue::Create());
  } else if (method == "setInspectedPageBounds") {
    // [{x, y, width, height}]: where a docked frontend left room for the page, in its own
    // view (top-left origin). The tab's delegate puts the page there, over DevTools.
    if (params->GetSize() > 0 && params->GetType(0) == VTYPE_DICTIONARY) {
      CefRefPtr<CefDictionaryValue> bounds = params->GetDictionary(0);
      const NSRect rect = NSMakeRect(Number(bounds, "x"), Number(bounds, "y"),
                                     Number(bounds, "width"), Number(bounds, "height"));
      dispatch_async(dispatch_get_main_queue(), ^{
        [tab devToolsInspectedPageBoundsChanged:rect];
      });
    }
  } else if (method == "setIsDocked") {
    // Answered (the frontend waits for it); where DevTools goes follows currentDockState.
  } else if (method == "closeWindow") {
    dispatch_async(dispatch_get_main_queue(), ^{
      [tab closeDevTools];
    });
  } else if (method == "bringToFront") {
    dispatch_async(dispatch_get_main_queue(), ^{
      [tab showDevTools];
    });
  } else if (method == "openInNewTab") {
    const std::string url = stringParam(0);
    if (UBIsAllowedPopupURL(url)) {
      NSString* target = ToNSString(url);
      dispatch_async(dispatch_get_main_queue(), ^{
        [tab popupRequestedWithURL:target background:NO];
      });
    }
  } else if (method == "copyText") {
    NSString* text = ToNSString(stringParam(0));
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString];
  } else if (method == "requestFileSystems") {
    CefRefPtr<CefListValue> arguments = CefListValue::Create();
    arguments->SetList(0, CefListValue::Create());
    CallFrontend("fileSystemsLoaded", arguments);
  } else if (method == "loadNetworkResource") {
    // Source maps and similar fetches are not supported yet: report a failed load.
    CefRefPtr<CefDictionaryValue> response = CefDictionaryValue::Create();
    response->SetInt("statusCode", 404);
    response->SetBool("urlValid", true);
    response->SetInt("netError", -2);
    response->SetString("netErrorName", "net::ERR_FAILED");
    response->SetString("messageOverride", "Usun Browser's DevTools can't load network resources yet");
    result = CefValue::Create();
    result->SetDictionary(response);
  }
  // Everything else (metrics, zoom, file system indexing, extensions...) is ignored.
  if (id > 0) {
    Ack(id, result);
  }
}

void UBDevToolsClient::Ack(int id, CefRefPtr<CefValue> result) {
  CefRefPtr<CefListValue> arguments = CefListValue::Create();
  arguments->SetInt(0, id);
  if (result) {
    arguments->SetValue(1, result);
  } else {
    arguments->SetNull(1);
  }
  CallFrontend("embedderMessageAck", arguments);
}

/// DevToolsAPI.<function>(arguments...), in the frontend page.
void UBDevToolsClient::CallFrontend(const std::string& function, CefRefPtr<CefListValue> arguments) {
  if (!browser_) {
    return;
  }
  CefRefPtr<CefValue> list = CefValue::Create();
  list->SetList(arguments);
  std::string json = ToJSON(list);  // "[a, b]"
  std::string script = "DevToolsAPI." + function + "(" + json.substr(1, json.size() - 2) + ");";
  browser_->GetMainFrame()->ExecuteJavaScript(script, kFrontendURL, 0);
}

#pragma mark - Preferences (the profile's own DevTools settings)

CefRefPtr<CefDictionaryValue> UBDevToolsClient::Preferences(const char* pref) const {
  CefRefPtr<CefRequestContext> context = browser_ ? browser_->GetHost()->GetRequestContext()
                                                  : (inspected_ ? inspected_->GetHost()->GetRequestContext() : nullptr);
  CefRefPtr<CefValue> value = context ? context->GetPreference(pref) : nullptr;
  if (value && value->GetType() == VTYPE_DICTIONARY) {
    return value->GetDictionary()->Copy(false);
  }
  return CefDictionaryValue::Create();
}

void UBDevToolsClient::StorePreferences(const char* pref, CefRefPtr<CefDictionaryValue> values) {
  CefRefPtr<CefRequestContext> context = browser_ ? browser_->GetHost()->GetRequestContext()
                                                  : (inspected_ ? inspected_->GetHost()->GetRequestContext() : nullptr);
  if (!context) {
    return;
  }
  CefRefPtr<CefValue> value = CefValue::Create();
  value->SetDictionary(values);
  CefString error;
  if (!context->SetPreference(pref, value, error)) {
    NSLog(@"Usun: could not store DevTools settings: %@", ToNSString(error));
  }
}

/// Stores one frontend setting (its value is a JSON string), or removes it (nullptr).
void UBDevToolsClient::SetPreference(const std::string& name, const std::string* value) {
  const char* pref = synced_prefs_.contains(name) ? kSyncedPrefs : kPrefs;
  CefRefPtr<CefDictionaryValue> values = Preferences(pref);
  if (value) {
    if (values->HasKey(name) && values->GetString(name).ToString() == *value) {
      return;  // unchanged
    }
    values->SetString(name, *value);
  } else if (values->HasKey(name)) {
    values->Remove(name);
  } else {
    return;
  }
  StorePreferences(pref, values);
}

#pragma mark - Protocol messages

bool UBDevToolsClient::OnDevToolsMessage(CefRefPtr<CefBrowser> browser,
                                         const void* message,
                                         size_t message_size) {
  const char* text = static_cast<const char*>(message);
  const int id = MessageID(text, message_size);
  if (id >= kTabMessageIDBase) {
    return false;  // UBTab's own call
  }
  if (id >= kOwnIdBase) {
    // The reply to our DOM.getNodeForLocation: show that node in the Elements panel, the
    // way the page's own "inspect" picker does (an Overlay.inspectNodeRequested event).
    CefRefPtr<CefValue> reply = CefParseJSON(CefString(std::string(text, message_size)), JSON_PARSER_RFC);
    CefRefPtr<CefDictionaryValue> result =
        reply && reply->GetType() == VTYPE_DICTIONARY && reply->GetDictionary()->GetType("result") == VTYPE_DICTIONARY
            ? reply->GetDictionary()->GetDictionary("result")
            : nullptr;
    if (result && result->HasKey("backendNodeId")) {
      CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
      params->SetInt("backendNodeId", result->GetInt("backendNodeId"));
      CefRefPtr<CefDictionaryValue> event = CefDictionaryValue::Create();
      event->SetString("method", "Overlay.inspectNodeRequested");
      event->SetDictionary("params", params);
      CefRefPtr<CefValue> value = CefValue::Create();
      value->SetDictionary(event);
      CefRefPtr<CefListValue> arguments = CefListValue::Create();
      arguments->SetString(0, ToJSON(value));
      CallFrontend("dispatchMessage", arguments);
    }
    return true;
  }
  CefRefPtr<CefListValue> arguments = CefListValue::Create();
  arguments->SetString(0, CefString(std::string(text, message_size)));
  CallFrontend("dispatchMessage", arguments);
  ++protocol_messages_;
  return true;  // handled: no OnDevToolsMethodResult / OnDevToolsEvent
}

void UBDevToolsClient::SendOwnProtocolMessage(const std::string& method,
                                              CefRefPtr<CefDictionaryValue> params) {
  if (!inspected_) {
    return;
  }
  CefRefPtr<CefDictionaryValue> message = CefDictionaryValue::Create();
  message->SetInt("id", kOwnIdBase + ++own_message_id_);
  message->SetString("method", method);
  message->SetDictionary("params", params);
  CefRefPtr<CefValue> value = CefValue::Create();
  value->SetDictionary(message);
  const std::string json = ToJSON(value);
  inspected_->GetHost()->SendDevToolsMessage(json.data(), json.size());
}

void UBDevToolsClient::InspectElementAt(const CefPoint& point) {
  pending_inspect_ = point;
  has_pending_inspect_ = true;
  MaybeInspectPendingPoint();
}

void UBDevToolsClient::MaybeInspectPendingPoint() {
  if (!has_pending_inspect_ || !overlay_ready_) {
    return;
  }
  has_pending_inspect_ = false;
  // Its reply comes after the frontend's own Overlay.enable reply (same session, in order).
  CefRefPtr<CefDictionaryValue> params = CefDictionaryValue::Create();
  params->SetInt("x", pending_inspect_.x);
  params->SetInt("y", pending_inspect_.y);
  params->SetBool("includeUserAgentShadowDOM", false);
  SendOwnProtocolMessage("DOM.getNodeForLocation", params);
}
