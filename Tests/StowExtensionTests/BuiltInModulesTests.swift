import Foundation
import StowExtensionSDK
import StowExtensions
import StowSampleExtension
import Testing

/// Checks each module Stow is built with, so a mistake in a new one shows here and not as an empty board.
@Suite struct BuiltInModulesTests {
    @Test func theHostAcceptsEveryModule() {
        let registry = ModuleRegistry(modules: BuiltInModules.all)
        #expect(registry.failures.isEmpty)
        #expect(registry.manifests.count == BuiltInModules.all.count)
    }

    @Test func everySectionBelongsToOneModule() {
        // The board's own sections, which GitHub fills.
        var taken: Set<String> = ["needsYou", "notes", "waiting", "watching", "merged"]
        for module in BuiltInModules.all {
            for section in module.manifest.sections {
                #expect(taken.insert(section.id).inserted, "\(section.id) is used twice")
            }
        }
    }

    @Test(arguments: BuiltInModules.all.map(\.descriptor.id))
    func itDrawsBeforeItsFirstRefresh(id: String) throws {
        let host = ModuleHost(modules: BuiltInModules.all)
        let manifest = try #require(host.registry.manifests[id])
        #expect(!manifest.summary.isEmpty, "Settings shows the summary beside the module's switch")
        for setting in manifest.settings where setting.defaultValue != .null {
            #expect(setting.accepted(setting.defaultValue) == setting.defaultValue, "\(setting.id)'s default fits it")
        }
        _ = try host.render(ModuleRequest(instanceID: UUID(), revision: 0, isStale: true), moduleID: id).get()
    }
}
