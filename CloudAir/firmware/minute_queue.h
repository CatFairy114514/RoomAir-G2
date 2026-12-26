// Minute queue shared by the G2 sampler and HTTPS sender. C++11, no allocations.
#pragma once
#include <math.h>
#include <stdint.h>
#include <string.h>
#include "frames.h"

namespace g2lab {
constexpr unsigned channels = 6;
constexpr unsigned capacity = 60;
constexpr unsigned maxPacket = 7 + 10 * channels;
constexpr unsigned missed = 0xffffffffu;
static_assert(sizeof(float) == 4, "MessagePack float32 required");

// Never send room name, MAC, network configuration or passwords.
struct Frame {
  uint32_t utc;
  float value[channels];
  uint32_t age[channels];
  void set(unsigned i, const daikin::Sample &s, uint32_t now, bool present = true) {
    const bool ok = present && s.valid(now) && isfinite(s.value);
    age[i] = ok ? uint32_t(now - s.at) : missed;
    value[i] = ok ? s.value : 0;
  }
};
static_assert(sizeof(Frame) == 52, "Check queued RAM budget");

inline void word(uint8_t *&p, uint8_t type, uint32_t x) {
  *p++ = type;
  for (int i = 24; i >= 0; i -= 8) *p++ = uint8_t(x >> i);
}

// Strict MessagePack subset. [1, epoch seconds, T, RH, CO2, PM2.5, PM10, TVOC, ...ages_ms]
// Absent/stale readings keep both slots nil, including CO2 during warmup.
inline size_t encode(const Frame &f, uint8_t (&buf)[maxPacket]) {
  uint8_t *p = buf;
  *p++ = 0x9e;
  *p++ = 1;
  word(p, 0xce, f.utc);
  for (unsigned i = 0; i < channels; ++i) {
    if (f.age[i] == missed) { *p++ = 0xc0; continue; }
    uint32_t bits;
    memcpy(&bits, &f.value[i], sizeof(bits));
    word(p, 0xca, bits);
  }
  for (unsigned i = 0; i < channels; ++i) {
    if (f.age[i] == missed) *p++ = 0xc0;
    else word(p, 0xce, f.age[i]);
  }
  return size_t(p - buf);
}

inline bool saneClock(uint64_t utc) {
  return utc >= 1704067200ull && utc <= 0x7fffffffull;
}

// The device adapter guards the copy/ack operations with a short critical
// section. No I/O inside the lock. A late ACK cannot pop a newer sample.
class Outbox {
  Frame slots_[capacity];
  unsigned head_ = 0, count_ = 0;
  uint32_t last_ = 0, lost_ = 0, rejected_ = 0;
public:
  bool push(const Frame &f) {
    if (!saneClock(f.utc) || f.utc / 60 <= last_) return false;
    last_ = f.utc / 60;
    if (count_ == capacity) {
      head_ = (head_ + 1) % capacity;
      --count_;
      ++lost_;
    }
    slots_[(head_ + count_) % capacity] = f;
    ++count_;
    return true;
  }
  bool peek(Frame &f) const {
    if (!count_) return false;
    f = slots_[head_];
    return true;
  }
  unsigned peekBatch(Frame *frames,unsigned limit) const {
    const unsigned n=count_<limit?count_:limit;
    for(unsigned i=0;i<n;++i)frames[i]=slots_[(head_+i)%capacity];
    return n;
  }
  // The receiver rejects a malformed/out-of-window row (400/422) or a
  // different value for a minute it has already stored (409). Retrying those
  // forever would prevent the next valid minute from being delivered.
  bool settle(uint32_t stamp, int status) {
    if (status != 204 && status != 400 && status != 409 && status != 422) return false;
    if (!count_ || slots_[head_].utc != stamp) return false;
    if (status != 204) ++rejected_;
    head_ = (head_ + 1) % capacity;
    --count_;
    return true;
  }
  void clear() { head_ = count_ = last_ = 0; }
  unsigned size() const { return count_; }
  uint32_t lost() const { return lost_; }
  uint32_t rejected() const { return rejected_; }
};

// Only a completed durable insert (or matching duplicate) returns 204.
// A full queue evicts the oldest sample. Don't discard on a transport error.
class Retry {
  unsigned failures_ = 0;
public:
  unsigned delaySeconds(int status) {
    if (status == 204 || status == 400 || status == 409 || status == 422) {
      failures_ = 0;
      return 2;
    }
    if (status == 401 || status == 403) return 300;
    if (status == 429 || (status >= 400 && status < 500)) return 60;
    if (failures_ < 6) ++failures_;
    return 1u << failures_;
  }
};

 } // namespace g2lab
