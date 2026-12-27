#pragma once
#include <stdbool.h>
// Presses or releases a key below the level of apps, like a real keyboard.
// macOS treats keys from other programs differently.
bool hardware_key(int code, bool down, bool again);
