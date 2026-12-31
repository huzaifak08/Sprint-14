#include "store_updates.h"

#include <flutter/standard_method_codec.h>
#include <shobjidl_core.h>  // before winrt, so that it knows classic COM
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Services.Store.h>

#include <string>
#include <utility>

namespace {

using flutter::EncodableValue;
using winrt::Windows::Foundation::IAsyncInfo;
using winrt::Windows::Services::Store::StoreContext;
using winrt::Windows::Services::Store::StorePackageUpdateState;

using Channel = flutter::MethodChannel<EncodableValue>;
using Result = std::shared_ptr<flutter::MethodResult<EncodableValue>>;

// Everything starts on the window's thread, and co_await comes back to it.

winrt::fire_and_forget Look(Result result) {
  try {
    const auto updates = co_await StoreContext::GetDefault()
                             .GetAppAndOptionalStorePackageUpdatesAsync();
    result->Success(EncodableValue(updates.Size() > 0));
  } catch (const winrt::hresult_error& e) {
    result->Error("store", winrt::to_string(e.message()));
  }
}

winrt::fire_and_forget ShowProgress(winrt::apartment_context ui,
                                    std::weak_ptr<Channel> to, int percent) {
  co_await ui;
  if (const auto channel = to.lock()) {
    channel->InvokeMethod("progress",
                          std::make_unique<EncodableValue>(percent));
  }
}

const char* TextOf(StorePackageUpdateState state) {
  switch (state) {
    case StorePackageUpdateState::Completed:
      return "done";
    case StorePackageUpdateState::Canceled:
      return "cancelled";
    default:
      return "failed";
  }
}

// |running| is what "cancel" stops.
winrt::fire_and_forget Install(Result result, std::weak_ptr<Channel> channel,
                               HWND window,
                               std::shared_ptr<IAsyncInfo> running) {
  auto state = StorePackageUpdateState::OtherError;
  try {
    const winrt::apartment_context ui;
    const auto store = StoreContext::GetDefault();
    winrt::check_hresult(
        store.as<IInitializeWithWindow>()->Initialize(window));
    const auto updates =
        co_await store.GetAppAndOptionalStorePackageUpdatesAsync();
    if (updates.Size() > 0) {
      // Opens the app again afterwards, if Windows allows it.
      RegisterApplicationRestart(
          nullptr, RESTART_NO_CRASH | RESTART_NO_HANG | RESTART_NO_REBOOT);
      const auto install =
          store.RequestDownloadAndInstallStorePackageUpdatesAsync(updates);
      *running = install.as<IAsyncInfo>();
      install.Progress([ui, channel](const auto&, const auto& status) {
        ShowProgress(ui, channel,
                     static_cast<int>(status.PackageDownloadProgress * 100));
      });
      state = (co_await install).OverallState();
    }
  } catch (const winrt::hresult_canceled&) {
    state = StorePackageUpdateState::Canceled;
  } catch (const winrt::hresult_error&) {
    state = StorePackageUpdateState::OtherError;
  }
  *running = nullptr;
  UnregisterApplicationRestart();
  result->Success(EncodableValue(std::string(TextOf(state))));
}

}  // namespace

StoreUpdates::StoreUpdates(flutter::BinaryMessenger* messenger, HWND window)
    : channel_(std::make_shared<Channel>(
          messenger, "digital_munshi/store",
          &flutter::StandardMethodCodec::GetInstance())) {
  const std::weak_ptr<Channel> channel = channel_;
  const auto running = std::make_shared<IAsyncInfo>(nullptr);
  channel_->SetMethodCallHandler(
      [window, channel, running](const auto& call, auto answer) {
        const Result result = std::move(answer);
        if (call.method_name() == "look") {
          Look(result);
        } else if (call.method_name() == "install") {
          Install(result, channel, window, running);
        } else if (call.method_name() == "cancel") {
          if (*running) running->Cancel();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}
