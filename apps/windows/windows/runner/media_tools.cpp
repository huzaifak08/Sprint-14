#include "media_tools.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Editing.h>
#include <winrt/Windows.Media.MediaProperties.h>
#include <winrt/Windows.Media.Transcoding.h>
#include <winrt/Windows.Storage.FileProperties.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Foundation::IAsyncOperationWithProgress;
using winrt::Windows::Media::Editing::MediaClip;
using winrt::Windows::Media::Editing::MediaComposition;
using winrt::Windows::Media::Editing::MediaTrimmingPreference;
using winrt::Windows::Media::Editing::VideoFramePrecision;
using winrt::Windows::Media::MediaProperties::MediaEncodingProfile;
using winrt::Windows::Media::MediaProperties::VideoEncodingQuality;
using winrt::Windows::Media::Transcoding::TranscodeFailureReason;
using winrt::Windows::Storage::CreationCollisionOption;
using winrt::Windows::Storage::StorageFile;
using winrt::Windows::Storage::StorageFolder;
using winrt::Windows::Storage::FileProperties::VideoOrientation;
using winrt::Windows::Storage::Streams::DataReader;

using Result = std::shared_ptr<flutter::MethodResult<EncodableValue>>;
using Rendering = IAsyncOperationWithProgress<TranscodeFailureReason, double>;

// As on the phone: at most 960 on the longer side.
constexpr double kLongestSide = 960;
// Three minutes, the longest video, stay under the 48 MB limit.
constexpr uint32_t kVideoBitsPerSecond = 1'600'000;
constexpr uint32_t kAudioBitsPerSecond = 128'000;

UINT DoneMessage() {
  static const UINT message =
      RegisterWindowMessageW(L"DigitalMunshi.MediaToolsDone");
  return message;
}

// Runs |work| on the window's thread.
void OnWindowThread(HWND window, std::function<void()> work) {
  auto* carried = new std::function<void()>(std::move(work));
  if (!PostMessageW(window, DoneMessage(), 0,
                    reinterpret_cast<LPARAM>(carried))) {
    delete carried;  // the window is gone
  }
}

// Runs |work| in the background and gives its answer to |result|.
void InBackground(HWND window, Result result,
                  std::function<EncodableValue()> work) {
  std::thread([window, result = std::move(result), work = std::move(work)] {
    winrt::init_apartment();
    try {
      auto answer = work();
      OnWindowThread(window, [result, answer = std::move(answer)] {
        result->Success(answer);
      });
    } catch (const winrt::hresult_error& e) {
      OnWindowThread(window,
                     [result, why = winrt::to_string(e.message())] {
                       result->Error("media", why);
                     });
    }
  }).detach();
}

std::wstring TextOf(const EncodableMap& arguments, const char* name) {
  const auto found = arguments.find(EncodableValue(name));
  if (found == arguments.end()) return L"";
  const auto* text = std::get_if<std::string>(&found->second);
  return text ? std::wstring(winrt::to_hstring(*text)) : L"";
}

// With the slashes Windows' newer functions insist on.
std::wstring WindowsPath(std::wstring path) {
  std::replace(path.begin(), path.end(), L'/', L'\\');
  return path;
}

struct Video {
  StorageFile file{nullptr};
  // As it is shown: a phone held upright records lying down, and notes how to
  // turn the picture.
  uint32_t width = 0;
  uint32_t height = 0;
  double milliseconds = 0;
};

Video Look(const std::wstring& path) {
  Video video;
  video.file = StorageFile::GetFileFromPathAsync(WindowsPath(path)).get();
  const auto about = video.file.Properties().GetVideoPropertiesAsync().get();
  video.width = about.Width();
  video.height = about.Height();
  const auto turned = about.Orientation();
  if (turned == VideoOrientation::Rotate90 ||
      turned == VideoOrientation::Rotate270) {
    std::swap(video.width, video.height);
  }
  video.milliseconds =
      std::chrono::duration<double, std::milli>(about.Duration()).count();
  if (video.width == 0 || video.height == 0) {
    throw winrt::hresult_error(E_FAIL, L"Not a video");
  }
  return video;
}

// The size of the copy: the same shape, no bigger than it was. Encoders want
// even numbers.
std::pair<uint32_t, uint32_t> SmallSize(const Video& video) {
  const double scale =
      std::min(1.0, kLongestSide / std::max(video.width, video.height));
  const auto even = [scale](uint32_t side) {
    return std::max(2u, static_cast<uint32_t>(side * scale / 2 + 0.5) * 2);
  };
  return {even(video.width), even(video.height)};
}

// What the plugin's MediaInfo reads.
EncodableValue Describe(const Video& video) {
  std::string path = winrt::to_string(video.file.Path());
  std::replace(path.begin(), path.end(), '\\', '/');  // no escaping needed
  const auto size = video.file.GetBasicPropertiesAsync().get().Size();
  return EncodableValue(
      "{\"path\":\"" + path + "\",\"width\":" + std::to_string(video.width) +
      ",\"height\":" + std::to_string(video.height) +
      ",\"duration\":" + std::to_string(video.milliseconds) +
      ",\"filesize\":" + std::to_string(size) + ",\"isCancel\":false}");
}

EncodableValue FirstFrame(const std::wstring& path) {
  const auto video = Look(path);
  const auto [width, height] = SmallSize(video);
  MediaComposition composition;
  composition.Clips().Append(MediaClip::CreateFromFileAsync(video.file).get());
  const auto picture =
      composition
          .GetThumbnailAsync(winrt::Windows::Foundation::TimeSpan{0}, width,
                             height, VideoFramePrecision::NearestFrame)
          .get();
  const auto size = static_cast<uint32_t>(picture.Size());
  DataReader reader(picture.GetInputStreamAt(0));
  reader.LoadAsync(size).get();
  std::vector<uint8_t> bytes(size);
  reader.ReadBytes(bytes);
  return EncodableValue(bytes);
}

// The video that is being made smaller; there is one at a time.
std::mutex g_rendering_lock;
Rendering g_rendering{nullptr};

EncodableValue MakeSmall(const std::wstring& path,
                         const std::function<void(double)>& on_progress) {
  const auto video = Look(path);
  const auto [width, height] = SmallSize(video);
  MediaComposition composition;
  composition.Clips().Append(MediaClip::CreateFromFileAsync(video.file).get());

  const auto profile =
      MediaEncodingProfile::CreateMp4(VideoEncodingQuality::HD720p);
  profile.Video().Width(width);
  profile.Video().Height(height);
  profile.Video().Bitrate(kVideoBitsPerSecond);
  profile.Audio().Bitrate(kAudioBitsPerSecond);

  wchar_t temp[MAX_PATH + 1];
  GetTempPathW(MAX_PATH + 1, temp);
  const auto folder = StorageFolder::GetFolderFromPathAsync(temp).get();
  const auto small =
      folder
          .CreateFileAsync(L"digital-munshi-video.mp4",
                           CreationCollisionOption::GenerateUniqueName)
          .get();
  try {
    const auto rendering = composition.RenderToFileAsync(
        small, MediaTrimmingPreference::Precise, profile);
    rendering.Progress(
        [on_progress](const auto&, double percent) { on_progress(percent); });
    {
      std::lock_guard lock(g_rendering_lock);
      g_rendering = rendering;
    }
    const auto failure = rendering.get();
    if (failure != TranscodeFailureReason::None) {
      throw winrt::hresult_error(E_FAIL, L"The video can't be converted");
    }
    return Describe(Look(std::wstring(small.Path())));
  } catch (const winrt::hresult_error&) {
    DeleteFileW(small.Path().c_str());
    throw;
  }
}

void StopMakingSmall() {
  std::lock_guard lock(g_rendering_lock);
  if (g_rendering) g_rendering.Cancel();
}

// Someone else may have made the file, so Office and PDF readers are told that
// it came from the internet: they then open it in their protected mode.
bool Open(const std::wstring& path) {
  const HANDLE mark =
      CreateFileW((path + L":Zone.Identifier").c_str(), GENERIC_WRITE, 0,
                  nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (mark != INVALID_HANDLE_VALUE) {
    constexpr char kInternet[] = "[ZoneTransfer]\r\nZoneId=3\r\n";
    DWORD written = 0;
    WriteFile(mark, kInternet, sizeof(kInternet) - 1, &written, nullptr);
    CloseHandle(mark);
  }
  return reinterpret_cast<INT_PTR>(ShellExecuteW(nullptr, L"open",
                                                 path.c_str(), nullptr, nullptr,
                                                 SW_SHOWNORMAL)) > 32;
}

}  // namespace

MediaTools::MediaTools(flutter::BinaryMessenger* messenger, HWND window)
    : videos_(std::make_shared<Channel>(
          messenger, "video_compress",
          &flutter::StandardMethodCodec::GetInstance())),
      files_(std::make_unique<Channel>(
          messenger, "digital_munshi/files",
          &flutter::StandardMethodCodec::GetInstance())) {
  std::weak_ptr<Channel> videos = videos_;
  videos_->SetMethodCallHandler([window, videos](const auto& call,
                                                 auto answer) {
    const Result result = std::move(answer);
    const auto* arguments = std::get_if<EncodableMap>(call.arguments());
    const auto path = arguments ? TextOf(*arguments, "path") : L"";
    if (call.method_name() == "getMediaInfo") {
      InBackground(window, result, [path] { return Describe(Look(path)); });
    } else if (call.method_name() == "getByteThumbnail") {
      InBackground(window, result, [path] { return FirstFrame(path); });
    } else if (call.method_name() == "compressVideo") {
      InBackground(window, result, [window, videos, path] {
        return MakeSmall(path, [window, videos](double percent) {
          OnWindowThread(window, [videos, percent] {
            if (const auto channel = videos.lock()) {
              channel->InvokeMethod("updateProgress",
                                    std::make_unique<EncodableValue>(percent));
            }
          });
        });
      });
    } else if (call.method_name() == "cancelCompression") {
      StopMakingSmall();
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
  files_->SetMethodCallHandler([](const auto& call, auto result) {
    const auto* path = std::get_if<std::string>(call.arguments());
    if (call.method_name() != "open" || !path) {
      result->NotImplemented();
      return;
    }
    result->Success(EncodableValue(
        Open(WindowsPath(std::wstring(winrt::to_hstring(*path))))));
  });
}

bool MediaTools::HandleMessage(UINT message, LPARAM lparam) {
  if (message != DoneMessage()) return false;
  const std::unique_ptr<std::function<void()>> work(
      reinterpret_cast<std::function<void()>*>(lparam));
  (*work)();
  return true;
}
