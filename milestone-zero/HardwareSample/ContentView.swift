import SwiftUI

struct ContentView: View {
    private let fileURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("appshelf-known-file.txt")
    private let testContents = "AppShelf hardware validation sentinel\n"

    @State private var status = "Checking sentinel…"

    var body: some View {
        VStack(spacing: 20) {
            Text("HardwareSample")
                .font(.title)
            Text(status)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                .padding()
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            Button("Create test file", action: createTestFile)
                .buttonStyle(.borderedProminent)
            Button("Read test file", action: readTestFile)
                .buttonStyle(.bordered)
        }
        .padding(24)
        .onAppear(perform: readTestFile)
    }

    private func createTestFile() {
        do {
            try Data(testContents.utf8).write(to: fileURL, options: .withoutOverwriting)
            status = "Created test file."
        } catch CocoaError.fileWriteFileExists {
            status = "Error: the sentinel already exists; it was left unchanged."
        } catch {
            status = "Error creating test file: \(error.localizedDescription)"
        }
    }

    private func readTestFile() {
        do {
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            status = "Read test file:\n\(contents)"
        } catch CocoaError.fileReadNoSuchFile {
            status = "Absent: create the test file when ready."
        } catch {
            status = "Error reading test file: \(error.localizedDescription)"
        }
    }
}
