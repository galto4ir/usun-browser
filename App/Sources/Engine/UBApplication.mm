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

/// Quit must close every browser first; CEF then ends the message loop, and main.swift
/// posts willTerminate and tears down. The delegate may cancel quit first.
/// NSTerminateLater is treated as NSTerminateNow: nothing in the app defers quit yet,
/// and supporting it would need replyToApplicationShouldTerminate: as well.
- (void)terminate:(id)sender {
  id<NSApplicationDelegate> delegate = self.delegate;
  if ([delegate respondsToSelector:@selector(applicationShouldTerminate:)] &&
      [delegate applicationShouldTerminate:self] == NSTerminateCancel) {
    return;
  }
  [UBEngine closeAllTabsAndQuit];
}

@end
