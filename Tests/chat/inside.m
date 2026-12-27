// Loads the editing tests into the test editor's own process. The tests read
// and edit the box through the same accessibility code a browser gives macOS,
// without touching the active window.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import "inside.h"

@interface NSObject (Attributes)
- (id)accessibilityAttributeValue:(NSString *)name;
- (id)accessibilityAttributeValue:(NSString *)name forParameter:(id)value;
- (NSArray *)accessibilityAttributeNames;
- (BOOL)accessibilityIsAttributeSettable:(NSString *)name;
- (void)accessibilitySetValue:(id)value forAttribute:(NSString *)name;
@end

id inside_get(NSObject *e, NSString *name) {
    @try {
        id value = [e accessibilityAttributeValue:name];
        if (!value && [name isEqual:@"AXChildren"] && [e respondsToSelector:@selector(accessibilityChildren)])
            value = [(id<NSAccessibility>)e accessibilityChildren];
        return value;
    } @catch (id problem) { return nil; }
}
id inside_ask(NSObject *e, NSString *name, id value) {
    @try { return [e accessibilityAttributeValue:name forParameter:value]; } @catch (id problem) { return nil; }
}
NSArray *inside_names(NSObject *e) { return [e accessibilityAttributeNames]; }
BOOL inside_can_set(NSObject *e, NSString *name) { return [e accessibilityIsAttributeSettable:name]; }
BOOL inside_set(NSObject *e, NSString *name, id value) {
    @try { [e accessibilitySetValue:value forAttribute:name]; return YES; } @catch (id problem) { return NO; }
}
void inside_key(NSWindow *window, CGEventRef event) {
    NSEvent *raw = [NSEvent eventWithCGEvent:event];
    NSEvent *key = [NSEvent keyEventWithType:raw.type location:NSZeroPoint modifierFlags:raw.modifierFlags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil
        characters:raw.characters charactersIgnoringModifiers:raw.charactersIgnoringModifiers isARepeat:NO keyCode:raw.keyCode];
    if (raw.type == NSEventTypeKeyDown) [window.firstResponder keyDown:key]; else [window.firstResponder keyUp:key];
}
static NSView *web(NSView *view) {
    if ([NSStringFromClass(view.class) containsString:@"RenderWidgetHostView"]) return view;
    for (NSView *child in view.subviews) { NSView *found = web(child); if (found) return found; }
    return nil;
}
NSWindow *inside_window(void) {
    for (NSWindow *window in NSApp.windows) {
        NSView *view = web(window.contentView);
        if (!view) continue;
        if (window.firstResponder != view) [window makeFirstResponder:view];
        return window;
    }
    return nil;
}
extern void inside_begin(void);
__attribute__((constructor)) static void start(void) {
    if (!getenv("TYPING_INSIDE") || [NSBundle.mainBundle.bundlePath containsString:@"Helper"]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ inside_begin(); });
}
