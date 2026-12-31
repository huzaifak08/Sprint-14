#ifndef RUNNER_STORE_UPDATES_H_
#define RUNNER_STORE_UPDATES_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// Asks the Microsoft Store for a newer version and installs it. Only works in
// the copy that came from the Store (lib/updates/store_updates.dart).
class StoreUpdates {
 public:
  // Windows shows its questions on top of |window|.
  StoreUpdates(flutter::BinaryMessenger* messenger, HWND window);

 private:
  std::shared_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_STORE_UPDATES_H_
