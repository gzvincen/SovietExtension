#pragma once

#if defined(__x86_64__)
#include "WeChatIntel.h"
#include <memory>

namespace VoiceMenu {
enum class Destination { File, Clipboard };
bool prepare(uintptr_t base, const WeChatIntel::Layout &layout);
void exportVoice(const std::weak_ptr<void> &selected, Destination destination);
}
#endif
