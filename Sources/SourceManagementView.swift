import SwiftUI

struct SourceManagementView: View {
    @ObservedObject var store: PanelStore

    @State private var editingSource: PanelSource?
    @State private var showEditor = false
    @State private var message = ""
    @State private var showMessage = false
    @State private var refreshingID: UUID?

    var body: some View {
        Section(header: Text("المصادر المحفوظة في هذه اللوحة")) {
            if store.sources.isEmpty {
                Text("لا توجد مصادر محفوظة في هذه اللوحة.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(store.sources) { source in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 10) {
                            Image(systemName: icon(for: source.type))
                                .foregroundColor(source.isEnabled ? .purple : .secondary)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(source.name)
                                    .font(.subheadline.bold())

                                Text(source.type + " · " + location(for: source))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)

                                if let date = source.lastSyncedAt {
                                    Text("آخر تحديث: \(date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                } else {
                                    Text("لم تتم مزامنته بعد")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }

                            Spacer()

                            Circle()
                                .fill(source.isEnabled ? Color.green : Color.red)
                                .frame(width: 8, height: 8)
                        }

                        HStack(spacing: 8) {
                            Button {
                                refresh(source)
                            } label: {
                                Label(
                                    refreshingID == source.id ? "جاري التحديث" : "تحديث",
                                    systemImage: "arrow.clockwise"
                                )
                            }
                            .disabled(refreshingID != nil || !source.isEnabled)
                            .buttonStyle(.bordered)
                            .font(.caption)

                            Button {
                                editingSource = source
                                showEditor = true
                            } label: {
                                Label("تعديل", systemImage: "pencil")
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)

                            Button {
                                store.toggleSource(id: source.id)
                            } label: {
                                Label(
                                    source.isEnabled ? "إيقاف" : "تفعيل",
                                    systemImage: source.isEnabled ? "pause.fill" : "play.fill"
                                )
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)

                            Spacer()

                            Button(role: .destructive) {
                                store.deleteSource(id: source.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            if let source = editingSource {
                SourceEditorSheet(source: source) { updated in
                    store.updateSource(updated)
                    editingSource = nil
                }
            }
        }
        .alert("المصادر", isPresented: $showMessage) {
            Button("حسنًا", role: .cancel) {}
        } message: {
            Text(message)
        }
    }

    private func icon(for type: String) -> String {
        switch type {
        case "Stremio": return "sparkles.tv"
        case "Xtream": return "server.rack"
        default: return "link"
        }
    }

    private func location(for source: PanelSource) -> String {
        if !source.host.isEmpty { return source.host }
        return source.url
    }

    private func refresh(_ source: PanelSource) {
        refreshingID = source.id

        let finish: (String) -> Void = { result in
            refreshingID = nil

            if result.hasPrefix("تم") {
                store.markSourceSynced(id: source.id)
            }

            message = result
            showMessage = true
        }

        switch source.type {
        case "Stremio":
            store.importFromStremioAddon(
                manifestURL: source.url,
                completion: finish
            )

        case "Xtream":
            store.importFromXtream(
                host: source.host,
                username: source.username,
                password: source.password,
                completion: finish
            )

        default:
            store.importFromM3UURL(
                source.url,
                sourceType: source.type,
                sourceName: source.name,
                sourceHost: source.host,
                sourceUsername: source.username,
                sourcePassword: source.password,
                completion: finish
            )
        }
    }
}

struct SourceEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State var source: PanelSource
    let onSave: (PanelSource) -> Void

    var body: some View {
        NavigationView {
            Form {
                Section("بيانات المصدر") {
                    TextField("اسم المصدر", text: $source.name)

                    TextField("نوع المصدر", text: $source.type)
                        .disabled(true)

                    TextField("الرابط", text: $source.url)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                }

                if source.type == "Xtream" {
                    Section("بيانات Xtream") {
                        TextField("Host", text: $source.host)
                            .textInputAutocapitalization(.never)

                        TextField("Username", text: $source.username)
                            .textInputAutocapitalization(.never)

                        SecureField("Password", text: $source.password)
                    }
                }

                Section {
                    Toggle("المصدر مفعّل", isOn: $source.isEnabled)
                }
            }
            .navigationTitle("تعديل المصدر")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("إلغاء") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("حفظ") {
                        onSave(source)
                        dismiss()
                    }
                    .disabled(
                        source.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        source.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}
