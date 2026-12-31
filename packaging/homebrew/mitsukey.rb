# masakichi41/homebrew-tap の Casks/mitsukey.rb のテンプレート
# version、sha256、OWNER/REPO は scripts/release.sh が設定する
#
# postflight_steps はサンドボックス内で実行され入力ソースを登録できないため、ユーザーに設定アプリで追加してもらう
cask "mitsukey" do
  version "0.9.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/OWNER/REPO/releases/download/v#{version}/Mitsukey-#{version}.zip"
  name "Mitsukey"
  desc "Japanese input method with live conversion"
  homepage "https://github.com/OWNER/REPO"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :golden_gate

  input_method "Mitsukey.app"
  app "Applications/Mitsukey Settings.app"

  uninstall quit: [
    "dev.masakichi41.inputmethod.Mitsukey",
    "dev.masakichi41.inputmethod.Mitsukey.Settings",
    "dev.masakichi41.inputmethod.Mitsukey.Updater",
  ]

  zap trash: [
    "~/Library/Application Support/Mitsukey",
    "~/Library/Caches/dev.masakichi41.inputmethod.Mitsukey",
    "~/Library/Caches/dev.masakichi41.inputmethod.Mitsukey.Updater",
    "~/Library/HTTPStorages/dev.masakichi41.inputmethod.Mitsukey.Updater",
    "~/Library/Preferences/dev.masakichi41.inputmethod.Mitsukey.plist",
    "~/Library/Preferences/dev.masakichi41.inputmethod.Mitsukey.Settings.plist",
  ]

  caveats <<~EOS
    Mitsukeyアプリを開き、「入力ソースに追加」の「追加」を押してください

    アンインストールの手順
      1. Mitsukeyアプリの「一般」で「アンインストール…」を押す
      2. brew uninstall mitsukey を実行する
  EOS
end
