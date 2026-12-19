#pragma once

#if defined(__x86_64__)
#include <cstdint>
#include <memory>

namespace VoiceMenu270604 {
enum class Destination { File, Clipboard };
bool prepare(uintptr_t base);
void exportVoice(const std::weak_ptr<void> &selected, Destination destination);
}
#endif
