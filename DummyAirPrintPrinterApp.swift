import SwiftUI

@main
struct DummyAirPrintPrinterApp: App {
    @StateObject private var printer1 = PrinterController(
        printerName: "Dummy AirPrint Printer 1",
        userDefaultsKey: "printer1.name"
    )
    @StateObject private var printer2 = PrinterController(
        printerName: "Dummy AirPrint Printer 2",
        userDefaultsKey: "printer2.name"
    )

    var body: some Scene {
        WindowGroup {
            ContentView(printer1: printer1, printer2: printer2)
                .frame(minWidth: 840, minHeight: 760)
        }
        .defaultSize(width: 920, height: 820)
        .windowResizability(.contentSize)
    }
}
