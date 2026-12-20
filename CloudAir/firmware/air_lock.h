#pragma once
#include <atomic>
#include <stdint.h>
namespace air {
enum Purpose : uint32_t { Free=0, Sending, Changing, Updating };
static std::atomic<uint32_t> active{Free};
class Lease {
  bool held;
public:
  explicit Lease(Purpose use) :held(false) {
    uint32_t idle=Free;
    held=active.compare_exchange_strong(idle, uint32_t(use));
  }
  ~Lease(){ if (held) active.store(Free); }
  explicit operator bool() const { return held; }
  Lease(const Lease&)=delete;
  Lease& operator=(const Lease&)=delete;
};
static bool clearForReset();
}
