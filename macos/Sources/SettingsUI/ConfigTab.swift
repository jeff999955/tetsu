// The "Config" tab of SettingsDialog.qml: profiles, export and import, About, and the log
// options.

#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers

extension SettingsUI {
	struct ConfigTab: View {
		@Bindable var settings: SettingsStore
		@State private var showProfiles = false
		@State private var showAbout = false
		@State private var transferError: String?
		#if os(iOS)
		@State private var showImporter = false
		@State private var exportDocument: ProfileDocument?
		@State private var showExporter = false
		#endif

		var body: some View {
			Form {
				Section {
					LabeledContent("Current Profile: \(settings.currentProfile.isEmpty ? Profiles.defaultName : settings.currentProfile)") {
						Button("Manage Profiles") { showProfiles = true }
					}
					LabeledContent("Settings File") {
						HStack {
							Button("Export settings to file") { exportSettings() }
							Button("Import settings from file") { importSettings() }
						}
					}
					LabeledContent("About") {
						Button("About Tetsu") { showAbout = true }
					}
					// TSK-903, DEC-901: on by default, at most once a day
					Toggle("Check for updates at launch", isOn: Binding(
						get: { UpdateCheck.isEnabled(settings) },
						set: { UpdateCheck.setEnabled($0, settings) }))
				}
				Section {
					Toggle("Sanitize Logs (checked)", isOn: $settings.logSanitize)
					Toggle("Verbose Logging (unchecked)", isOn: $settings.logVerbose)
				}
			}
			.formStyle(.grouped)
			.sheet(isPresented: $showProfiles) {
				ProfileManagerView(settings: settings, isPresented: $showProfiles)
			}
			.sheet(isPresented: $showAbout) {
				AboutView(isPresented: $showAbout)
			}
			.alert("Settings File", isPresented: Binding(
				get: { transferError != nil },
				set: { if !$0 { transferError = nil } })
			) {
				Button("OK", role: .cancel) {}
			} message: {
				Text(transferError ?? "")
			}
			#if os(iOS)
			.fileImporter(isPresented: $showImporter, allowedContentTypes: [.propertyList]) { result in
				switch result {
				case .success(let url):
					do {
						try PadProfileFiles.importProfile(from: url, into: settings)
					} catch {
						transferError = "Import failed: \(error.localizedDescription)"
					}
				case .failure(let error):
					transferError = "Import failed: \(error.localizedDescription)"
				}
			}
			.fileExporter(isPresented: $showExporter, document: exportDocument, contentType: .propertyList,
				defaultFilename: "Tetsu-\(settings.currentProfile.isEmpty ? "Default" : settings.currentProfile).plist") { result in
				exportDocument = nil
				if case .failure(let error) = result {
					transferError = "Export failed: \(error.localizedDescription)"
				}
			}
			#endif
		}

		/// `QmlSettings::exportSettings`: a save panel, then `Settings::ExportSettings`.
		private func exportSettings() {
			#if os(macOS)
			let profile = settings.currentProfile.isEmpty ? "Default" : settings.currentProfile
			let panel = NSSavePanel()
			panel.title = "Export \(profile) Profile To File"
			panel.allowedContentTypes = [.propertyList]
			panel.nameFieldStringValue = "Tetsu-\(profile).plist"
			panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
			guard panel.runModal() == .OK, let url = panel.url else { return }
			do {
				try SettingsTransfer.write(SettingsTransfer.exportProfile(settings), to: url)
			} catch {
				transferError = "Export failed: \(error.localizedDescription)"
			}
			#else
			do {
				exportDocument = try ProfileDocument(values: SettingsTransfer.exportProfile(settings))
				showExporter = true
			} catch {
				transferError = "Export failed: \(error.localizedDescription)"
			}
			#endif
		}

		/// `QmlSettings::importSettings`: an open panel, then `Settings::ImportSettings`.
		private func importSettings() {
			#if os(macOS)
			let panel = NSOpenPanel()
			panel.title = "Import Profile From File"
			panel.allowedContentTypes = [.propertyList]
			panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
			guard panel.runModal() == .OK, let url = panel.url else { return }
			do {
				SettingsTransfer.importProfile(try SettingsTransfer.read(url), into: settings)
			} catch {
				transferError = "Import failed: \(error.localizedDescription)"
			}
			#else
			showImporter = true
			#endif
		}
	}

	/// Port of ProfileDialog.qml, plus rename.
	struct ProfileManagerView: View {
		@Bindable var settings: SettingsStore
		@Binding var isPresented: Bool
		@State private var selection = Profiles.defaultName
		@State private var newName = ""
		@State private var deleteSelected = false
		@State private var renameTo = ""

		private var choices: [String] { Profiles.dialogChoices(settings) }
		private var isCreate: Bool { selection == Profiles.createNewName }
		private var isNamedOther: Bool {
			selection != Profiles.defaultName && !isCreate && selection != settings.currentProfile
		}
		private var isNamed: Bool { selection != Profiles.defaultName && !isCreate }

		var body: some View {
			VStack(spacing: 0) {
				Form {
					Picker("User Profile:", selection: $selection) {
						ForEach(choices, id: \.self) { Text($0).tag($0) }
					}
					if isCreate {
						TextField("New Profile Name", text: $newName)
					}
					if isNamedOther {
						Toggle("Delete selected profile", isOn: $deleteSelected)
					}
					if isNamed {
						HStack {
							TextField("Rename selected profile", text: $renameTo)
							Button("Rename") {
								if Profiles.rename(selection, to: renameTo, in: settings) {
									selection = renameTo.trimmingCharacters(in: .whitespaces)
									renameTo = ""
								}
							}
							.disabled(!Profiles.isValidNewName(renameTo, in: settings))
						}
					}
				}
				.formStyle(.grouped)
				HStack {
					Button("Cancel") { isPresented = false }
						.keyboardShortcut(.cancelAction)
					Spacer()
					Button(actionTitle) {
						apply()
						isPresented = false
					}
					.keyboardShortcut(.defaultAction)
					.disabled(!actionEnabled)
				}
				.padding(12)
			}
			.frame(minWidth: 480, minHeight: 300)
			.onAppear {
				selection = settings.currentProfile.isEmpty ? Profiles.defaultName : settings.currentProfile
			}
			.onChange(of: selection) {
				deleteSelected = false
				renameTo = ""
			}
		}

		private var actionTitle: String {
			if isNamedOther && deleteSelected { return "Delete Profile" }
			if isCreate { return "Create Profile" }
			return "Switch Profile"
		}

		/// ProfileDialog.qml `buttonEnabled`.
		private var actionEnabled: Bool {
			if isNamedOther && deleteSelected { return true }
			if isCreate { return Profiles.isValidNewName(newName, in: settings) }
			let current = settings.currentProfile.isEmpty ? Profiles.defaultName : settings.currentProfile
			return selection != current
		}

		/// ProfileDialog.qml `onAccepted`.
		private func apply() {
			if isNamedOther && deleteSelected {
				settings.deleteProfile(selection)
			} else if isCreate {
				Profiles.add(newName, in: settings)
			} else {
				Profiles.switchTo(selection, in: settings)
			}
		}
	}

	/// The About screen (docs/distribution/README.md, CON-704). Tetsu, its version and copyright,
	/// the credit to chiaki-ng and Chiaki, the AGPL-3.0 notice, the no-warranty text and the
	/// source link. AGPL-3.0 §5 and §13 need each of them. The same view shows on the Mac
	/// (Settings > Config) and on the iPad (the settings sheet > Config).
	struct AboutView: View {
		@Binding var isPresented: Bool

		static let copyright = "Copyright © 2026 Yang-Che Tseng"
		static let sourceURL = URL(string: "https://github.com/jeff999955/tetsu")!

		var body: some View {
			VStack(alignment: .leading, spacing: 12) {
				ScrollView {
					VStack(alignment: .leading, spacing: 12) {
						Text("Tetsu").font(.largeTitle.bold())
						Text("Version \(LibInfo.appVersion)")
						Text(Self.copyright)
						Text("Based on chiaki-ng (Street Pea, version \(LibInfo.version)) and Chiaki (Florian Märkl)")
						Text("""
							This program is free software: you can redistribute it and/or modify it under the terms \
							of the GNU Affero General Public License version 3 as published by the Free Software Foundation.
							""")
						Text("""
							This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; \
							without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. \
							See the GNU Affero General Public License for more details.
							""")
						VStack(alignment: .leading, spacing: 4) {
							Text("Source code")
							Link(Self.sourceURL.absoluteString, destination: Self.sourceURL)
						}
					}
					.fixedSize(horizontal: false, vertical: true)
					.textSelection(.enabled)
				}
				HStack {
					Spacer()
					Button("OK") { isPresented = false }
						.keyboardShortcut(.defaultAction)
				}
			}
			.padding(24)
			.frame(width: 480)
			.frame(minHeight: 420, maxHeight: 560)
		}
	}

}

// MARK: - Profiles

extension SettingsUI.Profiles {
		/// The last entry of the Qt profile list (`QmlSettings::profiles`).
		static let createNewName = "create new profile"

		/// `QmlSettings::profiles`: "default", the profiles, "create new profile".
		@MainActor
		static func dialogChoices(_ settings: SettingsStore) -> [String] {
			[defaultName] + settings.profiles + [createNewName]
		}

		@MainActor
		static func isValidNewName(_ name: String, in settings: SettingsStore) -> Bool {
			let name = name.trimmingCharacters(in: .whitespaces)
			return !name.isEmpty && name != defaultName && name != createNewName && !settings.profiles.contains(name)
		}

		/// "default" is the profile without a name.
		@MainActor
		static func switchTo(_ name: String, in settings: SettingsStore) {
			settings.currentProfile = name == defaultName ? "" : name
		}

		/// Creates the profile and makes it active (ProfileDialog.qml).
		@MainActor
		static func add(_ name: String, in settings: SettingsStore) {
			let name = name.trimmingCharacters(in: .whitespaces)
			guard isValidNewName(name, in: settings) else { return }
			settings.currentProfile = name
		}

		/// Moves the keys of `old` under the prefix of `new` and renames it in the list.
		/// The Qt app has no rename. Returns false if a name is not valid.
		@MainActor
		@discardableResult
		static func rename(_ old: String, to new: String, in settings: SettingsStore) -> Bool {
			let new = new.trimmingCharacters(in: .whitespaces)
			guard !old.isEmpty, old != defaultName, settings.profiles.contains(old),
				isValidNewName(new, in: settings) else { return false }
			let oldPrefix = SettingsStore.profilePrefix(old)
			let newPrefix = SettingsStore.profilePrefix(new)
			let wasCurrent = settings.currentProfile == old
			// profile_data.* keys are global: setRawValue writes them without a profile prefix.
			for (key, value) in settings.dictionaryRepresentation() where key.hasPrefix(oldPrefix) {
				settings.setRawValue(value, newPrefix + key.dropFirst(oldPrefix.count))
				settings.setRawValue(nil, key)
			}
			settings.profiles = settings.profiles.map { $0 == old ? new : $0 }
			if wasCurrent {
				settings.currentProfile = new
			}
			return true
		}
	}


// MARK: - Export and import

extension SettingsUI {
	/// Export and import of a profile's settings to a file.
	///
	/// The Qt app writes `.ini` files (QSettings IniFormat). This app writes property lists
	/// with the same keys in the dot form of SettingsStore.
	enum SettingsTransfer {
		static let thisProfileKey = "settings.this_profile"

		/// The key families of a profile (SettingsStore). Other keys of the domain, such as
		/// AppKit's "NSWindow Frame …" and panel paths in the app's own domain, are not
		/// settings: export and import leave them alone.
		static let profileKeyPrefixes = [
			"settings.", "keymap.", "registered_hosts.", "manual_hosts.", "hidden_hosts.", "controller_mappings.",
		]

		static func isProfileKey(_ key: String) -> Bool {
			profileKeyPrefixes.contains { key.hasPrefix($0) }
		}

		struct FormatError: LocalizedError {
			var errorDescription: String? { "The file is not a settings file." }
		}

		/// The setting keys of the current profile, without the profile prefix.
		@MainActor
		static func currentProfileValues(_ settings: SettingsStore) -> [String: Any] {
			let profile = settings.currentProfile
			var out: [String: Any] = [:]
			for (key, value) in settings.dictionaryRepresentation() {
				if profile.isEmpty {
					if !SettingsStore.isGlobalKey(key) && isProfileKey(key) { out[key] = value }
				} else {
					let prefix = SettingsStore.profilePrefix(profile)
					let stripped = String(key.dropFirst(prefix.count))
					if key.hasPrefix(prefix) && isProfileKey(stripped) { out[stripped] = value }
				}
			}
			return out
		}

		/// `Settings::ExportSettings`: the current profile's keys (hosts and controller mappings
		/// included) and `this_profile`.
		@MainActor
		static func exportProfile(_ settings: SettingsStore) -> [String: Any] {
			var out = currentProfileValues(settings)
			out[thisProfileKey] = settings.currentProfile
			return out
		}

		/// `Settings::ImportSettings`: makes the file's profile active, removes that profile's
		/// setting keys, and writes the file's setting keys. Other keys in the file are skipped.
		@MainActor
		static func importProfile(_ values: [String: Any], into settings: SettingsStore) {
			let profile = (values[thisProfileKey] as? String) ?? ""
			settings.currentProfile = profile
			for key in currentProfileValues(settings).keys {
				settings.setRawValue(nil, key)
			}
			for (key, value) in values where key != thisProfileKey && isProfileKey(key) && !SettingsStore.isGlobalKey(key) {
				settings.setRawValue(value, key)
			}
		}

		static func write(_ values: [String: Any], to url: URL) throws {
			let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
			try data.write(to: url, options: .atomic)
		}

		static func read(_ url: URL) throws -> [String: Any] {
			let data = try Data(contentsOf: url)
			guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
				throw FormatError()
			}
			return values
		}
	}
}
