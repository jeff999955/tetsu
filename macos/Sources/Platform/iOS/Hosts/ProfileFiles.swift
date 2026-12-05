// Profile import and export on iPadOS (docs/ipados/README.md, contract CON-607).
//
// The owner moves a registered PS5 from the Mac to the iPad with the profile that the Mac
// app exports (Settings > Config > Export). Two ways in:
// - Settings > Config > Import: a file picker (`.fileImporter` in ConfigTab).
// - Documents: the owner copies the .plist into the app's Documents folder with Finder or
//   Files (UIFileSharingEnabled). The app imports it once, on launch, then deletes it: the
//   file holds the PS5 keys.

import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension SettingsUI {
	enum PadProfileFiles {
		/// The file has no setting key of a profile. An import would only delete the current
		/// profile's keys (`SettingsTransfer.importProfile` removes them first).
		struct NoProfileKeysError: LocalizedError {
			var errorDescription: String? { "The file holds no profile settings." }
		}

		/// The result of the import of one file from Documents.
		enum Outcome: Equatable {
			/// Imported. `deleted` is false if the file could not be deleted after the import.
			case imported(name: String, deleted: Bool)
			/// Not imported. The file stays in Documents.
			case failed(name: String, reason: String)
		}

		/// True if `values` holds at least one setting key of a profile.
		static func hasProfileKeys(_ values: [String: Any]) -> Bool {
			values.keys.contains { key in
				key != SettingsTransfer.thisProfileKey && SettingsTransfer.isProfileKey(key)
					&& !SettingsStore.isGlobalKey(key)
			}
		}

		/// Reads the profile file at `url` and imports it into `settings`. Opens the security
		/// scope of a URL that a file picker gave. Throws and changes nothing for a bad file.
		@MainActor
		static func importProfile(from url: URL, into settings: SettingsStore) throws {
			let scoped = url.startAccessingSecurityScopedResource()
			defer {
				if scoped { url.stopAccessingSecurityScopedResource() }
			}
			let values = try SettingsTransfer.read(url)
			guard hasProfileKeys(values) else { throw NoProfileKeysError() }
			SettingsTransfer.importProfile(values, into: settings)
		}

		/// The .plist files directly in `directory`, sorted by name. Hidden files are skipped.
		static func profileFiles(in directory: URL, fileManager: FileManager = .default) -> [URL] {
			let urls = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
				options: [.skipsHiddenFiles])) ?? []
			return urls.filter { url in
				url.pathExtension.lowercased() == "plist"
					&& (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
			}.sorted { $0.lastPathComponent < $1.lastPathComponent }
		}

		/// Imports every .plist in `directory`, in name order. A file that imports is deleted.
		/// A bad file stays.
		@MainActor
		static func importFromDocuments(directory: URL, into settings: SettingsStore,
			fileManager: FileManager = .default) -> [Outcome] {
			var outcomes: [Outcome] = []
			for url in profileFiles(in: directory, fileManager: fileManager) {
				let name = url.lastPathComponent
				do {
					try importProfile(from: url, into: settings)
				} catch {
					AppLog.app.error("Profile import from Documents failed: \(error.localizedDescription, privacy: .public)")
					outcomes.append(.failed(name: name, reason: error.localizedDescription))
					continue
				}
				var deleted = true
				do {
					try fileManager.removeItem(at: url)
				} catch {
					deleted = false
					AppLog.app.error("Profile file not deleted after the import: \(error.localizedDescription, privacy: .public)")
				}
				AppLog.app.info("Imported a profile from Documents")
				outcomes.append(.imported(name: name, deleted: deleted))
			}
			return outcomes
		}

		/// True after the launch import ran in this process.
		@MainActor private static var launchImportDone = false

		/// The launch import: once per process, from the app's Documents folder.
		@MainActor
		static func importFromDocumentsOnLaunch(into settings: SettingsStore) -> [Outcome] {
			guard !launchImportDone else { return [] }
			launchImportDone = true
			guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
				return []
			}
			return importFromDocuments(directory: documents, into: settings)
		}

		/// The text of the message after a Documents import, or nil if no file was there.
		static func message(for outcomes: [Outcome]) -> (title: String, text: String)? {
			guard !outcomes.isEmpty else { return nil }
			var lines: [String] = []
			var failed = false
			for outcome in outcomes {
				switch outcome {
				case .imported(let name, let deleted):
					lines.append(deleted
						? "Imported \(name). The file was deleted from Documents."
						: "Imported \(name). Delete the file from Documents: it holds the console keys.")
				case .failed(let name, let reason):
					failed = true
					lines.append("Import of \(name) failed: \(reason) The file stays in Documents.")
				}
			}
			return (failed ? "Profile Import Failed" : "Profile Imported", lines.joined(separator: "\n"))
		}
	}

	/// The exported profile for `.fileExporter`: a property list, as on the Mac.
	struct ProfileDocument: FileDocument {
		static let readableContentTypes: [UTType] = [.propertyList]

		let data: Data

		init(values: [String: Any]) throws {
			data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
		}

		init(configuration: ReadConfiguration) throws {
			guard let data = configuration.file.regularFileContents else {
				throw SettingsTransfer.FormatError()
			}
			self.data = data
		}

		func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
			FileWrapper(regularFileWithContents: data)
		}
	}
}
