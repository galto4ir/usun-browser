#import "UBApplication.h"
#import "UBEngine.h"

#include "include/cef_application_mac.h"

@interface UBApplication () <CefAppProtocol>
@end

@implementation UBApplication {
  BOOL _handlingSendEvent;
}

- (BOOL)isHandlingSendEvent {
  return _handlingSendEvent;
}

- (void)setHandlingSendEvent:(BOOL)handlingSendEvent {
  _handlingSendEvent = handlingSendEvent;
}

- (void)sendEvent:(NSEvent*)event {
  CefScopedSendingEvent sendingEventScoper;
  [super sendEvent:event];
}

/// Quit must close every browser first; CEF then ends the message loop.
- (void)terminate:(id)sender {
  [UBEngine closeAllTabsAndQuit];
}

@end
