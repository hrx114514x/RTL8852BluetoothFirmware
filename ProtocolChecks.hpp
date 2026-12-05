// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once
#include <stdint.h>
#include <stddef.h>

enum { RTL_EVENT_MALFORMED = -2, RTL_EVENT_REJECTED = -1,
       RTL_EVENT_IGNORE = 0, RTL_EVENT_ACCEPTED = 1, RTL_EVENT_COMPLETE = 2 };

// Pure validation shared by the driver and host tests. Never accept a
// truncated event or a completion for a different outstanding opcode.
static inline int rtlEventOutcome(const uint8_t *event, size_t size, uint16_t opcode)
{
    if (!event || size < 2 || (size_t)event[1] + 2 > size)
        return RTL_EVENT_MALFORMED;
    if (event[0] == 0x0e) {
        if (event[1] < 4) return RTL_EVENT_MALFORMED;
        if ((uint16_t)(event[3] | ((uint16_t)event[4] << 8)) != opcode)
            return RTL_EVENT_IGNORE;
        return event[5] ? RTL_EVENT_REJECTED : RTL_EVENT_COMPLETE;
    }
    if (event[0] == 0x0f) {
        if (event[1] < 4) return RTL_EVENT_MALFORMED;
        if ((uint16_t)(event[4] | ((uint16_t)event[5] << 8)) != opcode)
            return RTL_EVENT_IGNORE;
        return event[2] ? RTL_EVENT_REJECTED : RTL_EVENT_ACCEPTED;
    }
    return RTL_EVENT_IGNORE;
}

static inline bool rtlFragmentPlan(uint32_t total, uint32_t fragment,
                                  uint8_t *index, uint32_t *offset, uint32_t *length)
{
    if (!total || !index || !offset || !length || fragment > total / 252)
        return false;
    const bool last = fragment == total / 252;
    *index = fragment ? (uint8_t)(((fragment - 1) % 127) + 1) : 0;
    if (last) *index |= 0x80;
    *offset = fragment * 252;
    *length = last ? total % 252 : 252;
    return true;
}

static inline bool rtlDownloadAckValid(const uint8_t *event, size_t size, uint8_t index)
{
    return rtlEventOutcome(event, size, 0xfc20) == RTL_EVENT_COMPLETE &&
           event[1] >= 5 && size >= 7 && event[6] == index;
}
