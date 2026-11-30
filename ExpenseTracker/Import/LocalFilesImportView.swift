import SwiftUI
import SwiftData

/// Виписки, що лежать у папці Documents самого додатка
/// (закинуті через Finder, Термінал або «Файли»).
struct LocalFilesImportView: View {
    @Environment(\.modelContext) private var context
    @State private var files: [URL] = []
    @State private var message: String?

    private static let supported: Set<String> = ["xlsx", "pdf"]

    var body: some View {
        List {
            if files.isEmpty {
                ContentUnavailableView("Папка порожня",
                                       systemImage: "folder",
                                       description: Text("Скопіюй файли виписок у папку додатка і онови список."))
            }
            ForEach(files, id: \.self) { url in
                Button {
                    importFile(url)
                } label: {
                    HStack {
                        Image(systemName: url.pathExtension.lowercased() == "pdf" ? "doc.richtext" : "tablecells")
                        Text(url.lastPathComponent)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "square.and.arrow.down")
                            .foregroundStyle(.tint)
                    }
                }
                .foregroundStyle(.primary)
            }
        }
        .navigationTitle("Файли додатка")
        .refreshable { reload() }
        .onAppear { reload() }
        .alert("Імпорт виписки",
               isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func reload() {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let contents = try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil) else {
            files = []
            return
        }
        files = contents
            .filter { Self.supported.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func importFile(_ url: URL) {
        do {
            let r = try StatementImporter.importFile(at: url, context: context)
            message = "\(r.accountName): додано \(r.added), пропущено дублів \(r.skipped)"
        } catch {
            message = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }
}
