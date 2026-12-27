#import <AppKit/AppKit.h>
#include "../../Sources/GemmaBridge.h"
id inside_get(NSObject *e, NSString *name);
id inside_ask(NSObject *e, NSString *name, id value);
NSArray *inside_names(NSObject *e);
BOOL inside_can_set(NSObject *e, NSString *name);
BOOL inside_set(NSObject *e, NSString *name, id value);
void inside_key(NSWindow *window, CGEventRef event);
NSWindow *inside_window(void);
