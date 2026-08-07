import SwiftUI

struct ContentView: View {
    @ObservedObject var printer1: PrinterController
    @ObservedObject var printer2: PrinterController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "printer.fill.and.paper.fill")
                        .font(.system(size: 34))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.string("Dummy AirPrint Printers"))
                            .font(.title2.bold())
                        Text(L10n.string("Control two test AirPrint printers independently."))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.string("Start Both")) {
                        printer1.start()
                        printer2.start()
                    }
                    .disabled(printer1.isRunning && printer2.isRunning)
                    Button(L10n.string("Stop Both")) {
                        printer1.stop()
                        printer2.stop()
                    }
                    .disabled(!printer1.isRunning && !printer2.isRunning)
                }

                PrinterPanel(controller: printer1)
                PrinterPanel(controller: printer2)

                Text(L10n.string("Connect your Mac and iPhone to the same Wi-Fi network, then open Share Sheet → Print → Printer on your iPhone."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .onAppear {
            printer1.start()
            printer2.start()
        }
        .onDisappear {
            printer1.stop()
            printer2.stop()
        }
    }
}

private struct PrinterPanel: View {
    @ObservedObject var controller: PrinterController

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: controller.isRunning ? "printer.fill" : "printer")
                        .font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(controller.printerName)
                            .font(.headline)
                        Text(controller.statusText)
                            .font(.subheadline)
                            .foregroundStyle(controller.isRunning ? .green : .secondary)
                    }
                    Spacer()
                    Button(controller.isRunning ? L10n.string("Stop") : L10n.string("Start")) {
                        controller.isRunning ? controller.stop() : controller.start()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(controller.isRunning ? .red : .accentColor)
                }

                HStack(spacing: 8) {
                    Text(L10n.string("Printer Name"))
                        .foregroundStyle(.secondary)
                    TextField(L10n.string("Printer Name"), text: $controller.printerName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            controller.applyPrinterName()
                        }
                    Button(L10n.string("Apply Name")) {
                        controller.applyPrinterName()
                    }
                }

                HStack(spacing: 8) {
                    Text(L10n.string("Description"))
                        .foregroundStyle(.secondary)
                    TextField(L10n.string("Description"), text: $controller.printerNote)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            controller.applyPrinterNote()
                        }
                    Button(L10n.string("Apply Description")) {
                        controller.applyPrinterNote()
                    }
                }

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        Text("IPP URL")
                            .foregroundStyle(.secondary)
                        Text(controller.ippURL ?? "—")
                            .textSelection(.enabled)
                    }
                    GridRow {
                        Text("UUID")
                            .foregroundStyle(.secondary)
                        Text(controller.printerUUID.uuidString)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }

                Divider()

                HStack {
                    Text(L10n.string("Log"))
                        .font(.subheadline.bold())
                    Spacer()
                    Button(L10n.string("Copy All")) {
                        controller.copyLogsToClipboard()
                    }
                    .disabled(controller.logs.isEmpty)
                    Button(L10n.string("Clear")) {
                        controller.clearLogs()
                    }
                    .disabled(controller.logs.isEmpty)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        Text(controller.logText.isEmpty ? L10n.string("No log entries") : controller.logText)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .id("log-bottom-\(controller.printerUUID.uuidString)")
                    }
                    .frame(height: 130)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                    .onChange(of: controller.logs.count) { _, count in
                        guard count > 0 else { return }
                        proxy.scrollTo("log-bottom-\(controller.printerUUID.uuidString)", anchor: .bottom)
                    }
                }
            }
            .padding(6)
        }
    }
}
