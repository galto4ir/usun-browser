#import "UBRendererApp.h"
#import "UBDevToolsIPC.h"
#import "UBLoginOrigin.h"
#import "UBExtensionShim.h"
#import "UBLoginScripts.h"
#import "UBNotificationScript.h"
#import "UBRendererIPC.h"

#include <unistd.h>

#include <string>

#include "include/base/cef_logging.h"
#include "include/cef_parser.h"
#include "include/cef_v8.h"

namespace {

/// Chromium's own adapter between the DevTools frontend and its embedder. Chromium
/// injects it only into its own DevTools windows, so we load it from the frontend's
/// bundle ourselves (a same-origin, synchronous request: it must run before the page's
/// modules, which read window.InspectorFrontendHost when they load).
constexpr char kLoadCompatibilityScript[] =
    "(function() {"
    "  const request = new XMLHttpRequest();"
    "  request.open('GET', 'devtools://devtools/bundled/devtools_compatibility.js', false);"
    "  request.send();"
    "  return request.status === 200 || request.status === 0 ? request.responseText : '';"
    "})()";

/// The native half of the frontend's InspectorFrontendHost (window.DevToolsHost).
class UBDevToolsHostHandler : public CefV8Handler {
 public:
  explicit UBDevToolsHostHandler(CefRefPtr<CefFrame> frame) : frame_(frame) {}
  UBDevToolsHostHandler(const UBDevToolsHostHandler&) = delete;
  UBDevToolsHostHandler& operator=(const UBDevToolsHostHandler&) = delete;

  bool Execute(const CefString& name,
               CefRefPtr<CefV8Value> object,
               const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& retval,
               CefString& exception) override {
    const std::string method = name.ToString();
    if (method == "sendMessageToEmbedder") {
      if (arguments.size() == 1 && arguments[0]->IsString()) {
        Send(arguments[0]->GetStringValue());
      }
    } else if (method == "copyText") {
      // The renderer has no pasteboard: the browser process copies it.
      if (arguments.size() == 1 && arguments[0]->IsString()) {
        CefRefPtr<CefListValue> params = CefListValue::Create();
        params->SetString(0, arguments[0]->GetStringValue());
        CefRefPtr<CefDictionaryValue> message = CefDictionaryValue::Create();
        message->SetInt("id", 0);
        message->SetString("method", "copyText");
        message->SetList("params", params);
        CefRefPtr<CefValue> value = CefValue::Create();
        value->SetDictionary(message);
        Send(CefWriteJSON(value, JSON_WRITER_DEFAULT));
      }
    } else if (method == "platform") {
      retval = CefV8Value::CreateString("mac");
    } else if (method == "isHostedMode") {
      retval = CefV8Value::CreateBool(false);
    } else if (method == "zoomFactor") {
      retval = CefV8Value::CreateDouble(1.0);
    } else if (method == "isolatedFileSystem") {
      retval = CefV8Value::CreateNull();  // no file system workspaces
    }
    // showContextMenuAtPoint, upgradeDraggedFileSystemPermissions: nothing to do (the
    // browser process turns on the frontend's own "soft" menus).
    return true;
  }

 private:
  void Send(const CefString& json) {
    CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_DEVTOOLS_EMBEDDER_MESSAGE);
    message->GetArgumentList()->SetString(0, json);
    frame_->SendProcessMessage(PID_BROWSER, message);
  }

  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(UBDevToolsHostHandler);
};

}  // namespace

void UBRendererApp::OnBrowserCreated(CefRefPtr<CefBrowser> browser,
                                     CefRefPtr<CefDictionaryValue> extra_info) {
  if (extra_info && extra_info->HasKey(UB_DEVTOOLS_EXTRA_INFO_KEY) &&
      extra_info->GetBool(UB_DEVTOOLS_EXTRA_INFO_KEY)) {
    devtools_browsers_.insert(browser->GetIdentifier());
  }
  if (extra_info && extra_info->HasKey(UB_TAB_EXTRA_INFO_KEY)) {
    tab_browsers_.insert(browser->GetIdentifier());
  }
}

void UBRendererApp::OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) {
  tab_browsers_.erase(browser->GetIdentifier());
  extension_info_.erase(browser->GetIdentifier());
  devtools_browsers_.erase(browser->GetIdentifier());
}

void UBRendererApp::OnLoadStart(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                TransitionType transition_type) {
  // Not in OnContextCreated: Chromium adds Notification to the page only after that.
  if (!devtools_browsers_.contains(browser->GetIdentifier())) {
    InstallNotifications(frame);
    InstallExtensionShim(browser, frame);
  }
  if (!frame->IsMain() || devtools_browsers_.contains(browser->GetIdentifier())) {
    return;
  }
  CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_RENDERER_PID_MESSAGE);
  message->GetArgumentList()->SetInt(0, static_cast<int>(getpid()));
  frame->SendProcessMessage(PID_BROWSER, message);
}

namespace {

/// Run in every page frame before its own scripts: remembers each <audio> or <video> that
/// starts playing, in the document or not (`new Audio()`), until it pauses, ends or empties.
/// The query below asks it. Kept under a global symbol, not an ordinary name.
constexpr char kMediaTrackerScript[] =
    "(function() {"
    "  const key = Symbol.for('usun.media');"
    "  if (window[key] || typeof HTMLMediaElement === 'undefined') return;"
    "  const playing = new Set();"
    "  const track = (m) => {"
    "    if (playing.has(m)) return;"
    "    playing.add(m);"
    "    const off = () => playing.delete(m);"
    "    for (const type of ['pause', 'ended', 'emptied']) m.addEventListener(type, off, { once: true });"
    "  };"
    "  const play = HTMLMediaElement.prototype.play;"
    "  HTMLMediaElement.prototype.play = function() { track(this); return play.apply(this, arguments); };"
    "  document.addEventListener('play', (e) => {"
    "    if (e.target instanceof HTMLMediaElement) track(e.target);"
    "  }, true);"
    "  Object.defineProperty(window, key, { value: () => {"
    "    const audible = (m) => !m.paused && !m.ended && !m.muted && m.volume > 0;"
    "    return [...playing].some(audible) || [...document.querySelectorAll('audio, video')].some(audible);"
    "  } });"
    "})()";

/// Run in every page frame: calls `report` (native, below) with whether the document has
/// a video in picture-in-picture each time one enters or leaves it. The events don't
/// bubble, so they are caught on their way down (capture). A video that left still
/// playing was sent back by "back to tab" (closing pauses it first; the pause may arrive
/// just after the event, hence the wait): then `backToTab`.
constexpr char kPictureInPictureWatchScript[] =
    "(function(report, backToTab) {"
    "  for (const type of ['enterpictureinpicture', 'leavepictureinpicture']) {"
    "    document.addEventListener(type, () => report(!!document.pictureInPictureElement), true);"
    "  }"
    "  document.addEventListener('leavepictureinpicture', (event) => {"
    "    const video = event.target;"
    "    setTimeout(() => {"
    "      if (!video.paused && !video.ended && !document.pictureInPictureElement) backToTab();"
    "    }, 250);"
    "  }, true);"
    "})";

/// The native `report` and `backToTab` of kPictureInPictureWatchScript: tell the browser process.
class UBPictureInPictureHandler : public CefV8Handler {
 public:
  explicit UBPictureInPictureHandler(CefRefPtr<CefFrame> frame) : frame_(frame) {}
  UBPictureInPictureHandler(const UBPictureInPictureHandler&) = delete;
  UBPictureInPictureHandler& operator=(const UBPictureInPictureHandler&) = delete;

  bool Execute(const CefString& name,
               CefRefPtr<CefV8Value> object,
               const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& retval,
               CefString& exception) override {
    if (!frame_->IsValid()) {
      return true;
    }
    if (name == "backToTab") {
      frame_->SendProcessMessage(PID_BROWSER, CefProcessMessage::Create(UB_PIP_BACK_TO_TAB_MESSAGE));
    } else if (arguments.size() == 1 && arguments[0]->IsBool()) {
      CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_PIP_CHANGED_MESSAGE);
      message->GetArgumentList()->SetBool(0, arguments[0]->GetBoolValue());
      frame_->SendProcessMessage(PID_BROWSER, message);
    }
    return true;
  }

 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(UBPictureInPictureHandler);
};

/// The native `report` of kLoginWatchScript. The address sent along is the frame's own, read
/// here, so a page can't claim to be another site.
class UBLoginReportHandler : public CefV8Handler {
 public:
  explicit UBLoginReportHandler(CefRefPtr<CefFrame> frame) : frame_(frame) {}
  UBLoginReportHandler(const UBLoginReportHandler&) = delete;
  UBLoginReportHandler& operator=(const UBLoginReportHandler&) = delete;

  bool Execute(const CefString& name,
               CefRefPtr<CefV8Value> object,
               const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& retval,
               CefString& exception) override {
    if (!frame_->IsValid() || arguments.size() != 8 || !arguments[0]->IsString() ||
        !arguments[1]->IsString() || !arguments[2]->IsString()) {
      return true;
    }
    const std::string url = frame_->GetURL().ToString();
    if (url.rfind("https://", 0) != 0 && url.rfind("http://", 0) != 0) {
      return true;  // no logins are saved for files and built-in pages
    }
    CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_LOGIN_EVENT_MESSAGE);
    CefRefPtr<CefListValue> list = message->GetArgumentList();
    list->SetString(0, arguments[0]->GetStringValue());
    list->SetString(1, url);
    list->SetString(2, arguments[1]->GetStringValue());
    list->SetString(3, arguments[2]->GetStringValue());
    for (size_t i = 3; i < 8; ++i) {
      const auto& number = arguments[i];
      list->SetDouble(i + 1, number->IsDouble() || number->IsInt() ? number->GetDoubleValue() : 0);
    }
    frame_->SendProcessMessage(PID_BROWSER, message);
    return true;
  }

 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(UBLoginReportHandler);
};

/// The native `post` of kNotificationScript.
class UBNotificationPostHandler : public CefV8Handler {
 public:
  explicit UBNotificationPostHandler(CefRefPtr<CefFrame> frame) : frame_(frame) {}
  UBNotificationPostHandler(const UBNotificationPostHandler&) = delete;
  UBNotificationPostHandler& operator=(const UBNotificationPostHandler&) = delete;

  bool Execute(const CefString& name,
               CefRefPtr<CefV8Value> object,
               const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& retval,
               CefString& exception) override {
    if (!frame_->IsValid() || arguments.size() != 6 || !arguments[0]->IsString() || !arguments[1]->IsInt()) {
      return true;
    }
    CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_NOTIFICATION_MESSAGE);
    CefRefPtr<CefListValue> list = message->GetArgumentList();
    list->SetString(0, arguments[0]->GetStringValue());
    list->SetString(1, frame_->GetURL());
    list->SetInt(2, arguments[1]->GetIntValue());
    for (size_t i = 2; i < 5; ++i) {
      list->SetString(i + 1, arguments[i]->IsString() ? arguments[i]->GetStringValue() : CefString());
    }
    list->SetBool(6, arguments[5]->IsBool() && arguments[5]->GetBoolValue());
    frame_->SendProcessMessage(PID_BROWSER, message);
    return true;
  }

 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(UBNotificationPostHandler);
};

/// Fills the login of a UB_LOGIN_FILL_MESSAGE, only into the origin it was saved for: the
/// frame may have gone to another page since the user picked it.
void FillLogin(CefRefPtr<CefFrame> frame, CefRefPtr<CefListValue> arguments) {
  if (arguments->GetSize() != 3) {
    return;
  }
  const std::string origin = UBLoginOriginOf(frame->GetURL());
  if (origin.empty() || origin != arguments->GetString(0).ToString()) {
    return;
  }
  CefRefPtr<CefV8Context> context = frame->GetV8Context();
  if (!context || !context->Enter()) {
    return;
  }
  CefRefPtr<CefV8Value> fill;
  CefRefPtr<CefV8Exception> exception;
  if (context->Eval(kLoginFillScript, CefString(), 0, fill, exception) && fill && fill->IsFunction()) {
    fill->ExecuteFunction(nullptr, {CefV8Value::CreateString(arguments->GetString(1)),
                                    CefV8Value::CreateString(arguments->GetString(2))});
  }
  context->Exit();
}

/// True if the frame plays sound (an audible element the tracker saw, or one in the page).
constexpr char kMediaPlayingScript[] =
    "(function() {"
    "  const audible = window[Symbol.for('usun.media')];"
    "  if (audible) return audible();"
    "  return [...document.querySelectorAll('audio, video')]"
    "    .some((m) => !m.paused && !m.ended && !m.muted && m.volume > 0);"
    "})()";

}  // namespace

bool UBRendererApp::OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                             CefRefPtr<CefFrame> frame,
                                             CefProcessId source_process,
                                             CefRefPtr<CefProcessMessage> message) {
  if (source_process == PID_BROWSER && message->GetName() == UB_LOGIN_FILL_MESSAGE && frame) {
    FillLogin(frame, message->GetArgumentList());
    return true;
  }
  if (source_process == PID_BROWSER && message->GetName() == UB_EXTENSION_INFO_MESSAGE) {
    CefRefPtr<CefListValue> list = message->GetArgumentList();
    extension_info_[browser->GetIdentifier()] = {list->GetInt(0), list->GetString(1), list->GetString(2)};
    return true;
  }
  if (source_process == PID_BROWSER && message->GetName() == UB_NOTIFICATION_EVENT_MESSAGE && frame) {
    auto found = notifications_.find(frame->GetIdentifier().ToString());
    if (found != notifications_.end()) {
      const auto target = found->second;  // a handler may end the page
      if (target.first->Enter()) {
        CefRefPtr<CefListValue> list = message->GetArgumentList();
        target.second->ExecuteFunction(nullptr, {CefV8Value::CreateInt(list->GetInt(0)),
                                                 CefV8Value::CreateString(list->GetString(1))});
        target.first->Exit();
      }
    }
    return true;
  }
  if (source_process != PID_BROWSER || message->GetName() != UB_MEDIA_QUERY_MESSAGE || !frame) {
    return false;
  }
  CefRefPtr<CefV8Context> context = frame->GetV8Context();
  if (!context || !context->Enter()) {
    return true;  // no script context: nothing plays
  }
  CefRefPtr<CefV8Value> result;
  CefRefPtr<CefV8Exception> exception;
  const bool playing = context->Eval(kMediaPlayingScript, CefString(), 0, result, exception) &&
                       result && result->IsBool() && result->GetBoolValue();
  context->Exit();
  if (playing) {
    frame->SendProcessMessage(PID_BROWSER, CefProcessMessage::Create(UB_MEDIA_PLAYING_MESSAGE));
  }
  return true;
}

namespace {

/// The shim's `open`.
class UBExtensionOpenHandler : public CefV8Handler {
 public:
  explicit UBExtensionOpenHandler(CefRefPtr<CefFrame> frame) : frame_(frame) {}
  UBExtensionOpenHandler(const UBExtensionOpenHandler&) = delete;
  UBExtensionOpenHandler& operator=(const UBExtensionOpenHandler&) = delete;

  bool Execute(const CefString& name, CefRefPtr<CefV8Value> object, const CefV8ValueList& arguments,
               CefRefPtr<CefV8Value>& retval, CefString& exception) override {
    if (frame_->IsValid() && arguments.size() == 1 && arguments[0]->IsString()) {
      CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_EXTENSION_OPEN_MESSAGE);
      message->GetArgumentList()->SetString(0, arguments[0]->GetStringValue());
      frame_->SendProcessMessage(PID_BROWSER, message);
    }
    return true;
  }

 private:
  CefRefPtr<CefFrame> frame_;
  IMPLEMENT_REFCOUNTING(UBExtensionOpenHandler);
};

}  // namespace

void UBRendererApp::InstallExtensionShim(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame) {
  if (!frame->IsMain() || !tab_browsers_.contains(browser->GetIdentifier()) ||
      frame->GetURL().ToString().rfind("chrome-extension://", 0) != 0) {
    return;
  }
  CefRefPtr<CefV8Context> context = frame->GetV8Context();
  if (!context || !context->Enter()) {
    return;
  }
  CefRefPtr<CefV8Value> install, symbol;
  CefRefPtr<CefV8Exception> exception;
  if (context->Eval(kExtensionShim, CefString(), 0, install, exception) && install && install->IsFunction()) {
    const auto found = extension_info_.find(browser->GetIdentifier());
    const ExtensionInfo known = found == extension_info_.end() ? ExtensionInfo() : found->second;
    CefRefPtr<CefV8Value> info = CefV8Value::CreateObject(nullptr, nullptr);
    info->SetValue("id", CefV8Value::CreateInt(known.tab_id), V8_PROPERTY_ATTRIBUTE_NONE);
    info->SetValue("url", CefV8Value::CreateString(known.url), V8_PROPERTY_ATTRIBUTE_NONE);
    info->SetValue("popup", CefV8Value::CreateBool(extension_info_.contains(browser->GetIdentifier())), V8_PROPERTY_ATTRIBUTE_NONE);
    info->SetValue("title", CefV8Value::CreateString(known.title), V8_PROPERTY_ATTRIBUTE_NONE);
    CefRefPtr<CefV8Value> find = install->ExecuteFunction(
        nullptr, {info, CefV8Value::CreateFunction("open", new UBExtensionOpenHandler(frame))});
    // Where the browser process finds it (UBExtensionPopup).
    if (find && find->IsFunction() &&
        context->Eval("((f) => { globalThis[Symbol.for('usun.find')] = f; })", CefString(), 0, symbol, exception) &&
        symbol && symbol->IsFunction()) {
      symbol->ExecuteFunction(nullptr, {find});
    }
  } else if (exception) {
    LOG(ERROR) << "Usun: the extension script failed: " << exception->GetMessage().ToString();
  }
  context->Exit();
}

void UBRendererApp::InstallNotifications(CefRefPtr<CefFrame> frame) {
  CefRefPtr<CefV8Context> context = frame->GetV8Context();
  if (!context || !context->Enter()) {
    return;
  }
  CefRefPtr<CefV8Value> install;
  CefRefPtr<CefV8Exception> exception;
  if (context->Eval(kNotificationScript, CefString(), 0, install, exception) && install && install->IsFunction()) {
    CefRefPtr<CefV8Value> fire = install->ExecuteFunction(
        nullptr, {CefV8Value::CreateFunction("post", new UBNotificationPostHandler(frame))});
    if (fire && fire->IsFunction()) {
      notifications_[frame->GetIdentifier().ToString()] = {context, fire};
    }
  }
  context->Exit();
}

void UBRendererApp::OnContextReleased(CefRefPtr<CefBrowser> browser,
                                      CefRefPtr<CefFrame> frame,
                                      CefRefPtr<CefV8Context> context) {
  std::erase_if(notifications_, [&](const auto& entry) { return entry.second.first->IsSame(context); });
}

void UBRendererApp::OnContextCreated(CefRefPtr<CefBrowser> browser,
                                     CefRefPtr<CefFrame> frame,
                                     CefRefPtr<CefV8Context> context) {
  if (!devtools_browsers_.contains(browser->GetIdentifier())) {
    CefRefPtr<CefV8Value> ignored;
    CefRefPtr<CefV8Exception> exception;
    context->Eval(kMediaTrackerScript, CefString(), 0, ignored, exception);
    CefRefPtr<CefV8Value> watch;
    if (context->Eval(kPictureInPictureWatchScript, CefString(), 0, watch, exception) && watch &&
        watch->IsFunction()) {
      CefRefPtr<CefV8Handler> handler = new UBPictureInPictureHandler(frame);
      CefV8ValueList arguments{CefV8Value::CreateFunction("report", handler),
                               CefV8Value::CreateFunction("backToTab", handler)};
      watch->ExecuteFunction(nullptr, arguments);
    }
    CefRefPtr<CefV8Value> logins;
    if (context->Eval(kLoginWatchScript, CefString(), 0, logins, exception) && logins &&
        logins->IsFunction()) {
      logins->ExecuteFunction(
          nullptr, {CefV8Value::CreateFunction("report", new UBLoginReportHandler(frame))});
    }
    return;
  }
  if (!frame->IsMain() ||
      frame->GetURL().ToString().rfind(UB_DEVTOOLS_FRONTEND_ORIGIN, 0) != 0) {
    return;
  }
  CefRefPtr<CefV8Value> host = CefV8Value::CreateObject(nullptr, nullptr);
  CefRefPtr<CefV8Handler> handler = new UBDevToolsHostHandler(frame);
  for (const char* name : {"sendMessageToEmbedder", "copyText", "platform", "isHostedMode",
                           "zoomFactor", "isolatedFileSystem", "showContextMenuAtPoint",
                           "upgradeDraggedFileSystemPermissions"}) {
    host->SetValue(name, CefV8Value::CreateFunction(name, handler), V8_PROPERTY_ATTRIBUTE_READONLY);
  }
  context->GetGlobal()->SetValue("DevToolsHost", host, V8_PROPERTY_ATTRIBUTE_READONLY);

  CefRefPtr<CefV8Value> script;
  CefRefPtr<CefV8Exception> exception;
  if (!context->Eval(kLoadCompatibilityScript, CefString(), 0, script, exception) ||
      !script->IsString() || script->GetStringValue().empty()) {
    LOG(ERROR) << "Usun: could not load devtools_compatibility.js";
    return;
  }
  CefRefPtr<CefV8Value> ignored;
  if (!context->Eval(script->GetStringValue(), "devtools://devtools/bundled/devtools_compatibility.js",
                     1, ignored, exception)) {
    LOG(ERROR) << "Usun: devtools_compatibility.js failed: "
               << (exception ? exception->GetMessage().ToString() : std::string());
  }
}
