# Dummy AirPrint Printer

A tiny macOS app that advertises two virtual AirPrint printers on your local network for iPhone/iPad print UI testing.

It is useful when you need to test `UIPrintInteractionController`, the Print activity in `UIActivityViewController`, printer discovery, or printer availability behavior without owning an AirPrint-capable printer.

> This project is intended for development and testing only. It is not a production print server.

## Features

- Advertises two independent virtual AirPrint printers via Bonjour/mDNS
- Implements the minimum IPP behavior needed for iOS/iPadOS printer selection
- Rename each virtual printer and republish it to iPhone/iPad
- Start or stop each printer independently
- Start or stop both printers at once
- Accepts print jobs and discards their payloads
- Displays copyable per-printer logs
- English by default
- Japanese UI automatically used when macOS prefers Japanese

## Requirements

- macOS 14.6 or later
- Xcode 26 or later recommended
- Mac and iPhone/iPad connected to the same local network

## Run

1. Open `DummyAirPrintPrinter.xcodeproj` in Xcode.
2. Select your development team in **Signing & Capabilities** if Xcode asks for one.
3. Run the app on **My Mac**.
4. Allow local network access if macOS prompts you.
5. On the iPhone/iPad, open **Share → Print → Printer**.
6. Optionally rename either printer in the app and click **Apply Name**.
7. Select the displayed printer name on iPhone/iPad.

The printers are advertised as `_ipp._tcp` services with the `_universal` subtype used by AirPrint discovery.

## Verify Bonjour discovery

```sh
dns-sd -B _universal._sub._ipp._tcp local.
```

You should see both virtual printers while they are running.

To inspect one service:

```sh
dns-sd -L "Dummy AirPrint Printer 1" _ipp._tcp local.
```

## Localization

English is the development/default language. Japanese translations live in `ja.lproj/Localizable.strings` and are selected automatically by macOS when Japanese is preferred.

To add another language, create `<language>.lproj/Localizable.strings` and translate the existing keys.

## How it works

The app starts a lightweight TCP listener for each printer, advertises it through Bonjour, and responds to the IPP requests iOS uses while discovering and selecting a printer. It supports the IPP operations needed by this test app, including `Get-Printer-Attributes`, `Validate-Job`, and `Print-Job`.

Print-job data is intentionally discarded.

## Limitations

- Not a complete IPP implementation
- Does not produce printed output
- Does not support TLS/IPPS
- Intended for local development networks only
- AirPrint behavior may change across iOS/macOS releases

## License

MIT. See [LICENSE](LICENSE).

---

## 日本語

iPhone/iPadのAirPrintプリンタ選択UIをテストするための、macOS用ダミーAirPrintプリンタです。

2台の仮想プリンタをBonjourで公開し、それぞれ個別に開始・停止できます。印刷ジョブは受信後に破棄するため、実際のプリンタは不要です。

macOSの優先言語が日本語の場合、アプリUIとログは自動的に日本語表示になります。それ以外の環境では英語がデフォルトです。

### 実行方法

1. `DummyAirPrintPrinter.xcodeproj` をXcodeで開きます。
2. 必要に応じて **Signing & Capabilities** でDevelopment Teamを選択します。
3. **My Mac** で実行します。
4. iPhone/iPadとMacを同じネットワークに接続します。
5. iPhone/iPadで **共有 → プリント → プリンタ** を開きます。
6. `Dummy AirPrint Printer 1` または `Dummy AirPrint Printer 2` を選択します。
