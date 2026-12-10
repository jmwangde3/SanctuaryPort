#pragma once

#include <cstdint>

namespace SanctuaryFrameTrace {
using Id = std::uint64_t;
Id Next();
void Mark(Id frame, const wchar_t* stage);

// Carries the queued frame into nested Vulkan calls on the same thread.
inline thread_local Id current{};
struct Scope {
    Id previous = current;
    explicit Scope(Id frame) { current = frame; }
    ~Scope() { current = previous; }
};
inline void Mark(const wchar_t* stage) {
    if (current) Mark(current, stage);
}
} // namespace SanctuaryFrameTrace
