// ChoboDownloader: the Background Assets downloader extension of the store-packs build, from Xcode 27.2's
// "Background Download" template, type "Apple-Hosted, Managed" (StoreDownloaderExtension: the system schedules the
// Apple-hosted downloads; "There's no other extension code to write", WWDC25 325). Both packs are on demand, so
// shouldDownload only matters for a prefetch fallback and for pack ids of other app versions: it allows only the
// ids this build pins, and only at or above the memory floor.
// Twins: lib/app/model_files.dart (kModelPackId, kAdapterPackId, kMinPhysicalMemory) and Runner/PackChannel.swift;
// test/policy/model_packs_policy_test.dart checks that they agree.
import BackgroundAssets
import ExtensionFoundation
import Foundation
import StoreKit

@main
struct ChoboDownloaderExtension: StoreDownloaderExtension {
  static let pinnedPackIDs: Set<String> = ["model-gemma4e2b-q4km-1", "addon-v3b-clean-1"]
  static let minPhysicalMemory: UInt64 = 5_000_000_000

  func shouldDownload(_ assetPack: AssetPack) -> Bool {
    Self.pinnedPackIDs.contains(assetPack.id) && ProcessInfo.processInfo.physicalMemory >= Self.minPhysicalMemory
  }
}
