#import "UBRendererApp.h"
#import "UBDevToolsIPC.h"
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
}

void UBRendererApp::OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) {
  devtools_browsers_.erase(browser->GetIdentifier());
}

void UBRendererApp::OnLoadStart(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                TransitionType transition_type) {
  if (!frame->IsMain() || devtools_browsers_.contains(browser->GetIdentifier())) {
    return;
  }
  CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create(UB_RENDERER_PID_MESSAGE);
  message->GetArgumentList()->SetInt(0, static_cast<int>(getpid()));
  frame->SendProcessMessage(PID_BROWSER, message);
}

void UBRendererApp::OnContextCreated(CefRefPtr<CefBrowser> browser,
                                     CefRefPtr<CefFrame> frame,
                                     CefRefPtr<CefV8Context> context) {
  if (!devtools_browsers_.contains(browser->GetIdentifier()) || !frame->IsMain() ||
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
