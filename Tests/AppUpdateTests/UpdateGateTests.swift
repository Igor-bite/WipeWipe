import Foundation
import Testing
import AppUpdate

struct UpdateGateTests {
    private func conditions(
        hasTeamID: Bool = true,
        appPath: String = "/Applications/WipeWipe.app",
        volumeIsReadOnly: Bool = false,
        folderIsWritable: Bool = true,
        appIsBusy: Bool = false
    ) -> InstallConditions {
        InstallConditions(
            hasTeamID: hasTeamID, appPath: appPath, volumeIsReadOnly: volumeIsReadOnly,
            folderIsWritable: folderIsWritable, appIsBusy: appIsBusy
        )
    }

    @Test func allClearAllowsInstall() {
        #expect(updateBlock(conditions()) == nil)
    }

    @Test func blocksInPriorityOrder() {
        #expect(updateBlock(conditions(hasTeamID: false, appIsBusy: true)) == .notDeveloperID)
        #expect(updateBlock(conditions(appPath: "/private/var/folders/x/AppTranslocation/ABC/d/WipeWipe.app", appIsBusy: true)) == .notInstalled)
        #expect(updateBlock(conditions(volumeIsReadOnly: true, folderIsWritable: false)) == .notInstalled)
        #expect(updateBlock(conditions(folderIsWritable: false, appIsBusy: true)) == .notWritable(folder: "/Applications"))
        #expect(updateBlock(conditions(appIsBusy: true)) == .appIsBusy)
    }
}
