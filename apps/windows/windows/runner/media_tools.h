#ifndef RUNNER_MEDIA_TOOLS_H_
#define RUNNER_MEDIA_TOOLS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// What the chat needs from Windows itself:
// - the Windows side of the video_compress plugin, which only has Android and
//   iOS ones: a video's length, a frame of it, and a smaller copy to send;
// - opening a document or video in the program Windows has for it.
class MediaTools {
 public:
  // |window| gets the answers of the background work (see HandleMessage).
  MediaTools(flutter::BinaryMessenger* messenger, HWND window);

  // Finishes background work, on the window's thread as Flutter wants it.
  // Returns false for other messages.
  static bool HandleMessage(UINT message, LPARAM lparam);

 private:
  using Channel = flutter::MethodChannel<flutter::EncodableValue>;

  std::shared_ptr<Channel> videos_;
  std::unique_ptr<Channel> files_;
};

#endif  // RUNNER_MEDIA_TOOLS_H_
