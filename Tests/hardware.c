#include "hardware.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDLib.h>
#include <IOKit/hidsystem/IOLLEvent.h>
#include <mach/mach.h>
#include <string.h>

bool hardware_key(int code, bool down, bool again) {
    static io_connect_t connection = 0;
    if (!connection) {
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"));
        if (!service || IOServiceOpen(service, mach_task_self(), kIOHIDParamConnectType, &connection)) return false;
        IOObjectRelease(service);
    }
    NXEventData data;
    memset(&data, 0, sizeof data);
    IOGPoint place = {0, 0};
    data.key.keyCode = (UInt16)code;
    data.key.repeat = again;
    return !IOHIDPostEvent(connection, down ? NX_KEYDOWN : NX_KEYUP, place, &data, kNXEventDataVersion, 0, 0);
}
