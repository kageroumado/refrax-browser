import AppKit

// MARK: - Window Chrome

extension RefraxWindowController {
    /// AppKit's close, minimize, and zoom buttons stand in the sidebar's title bar while the
    /// sidebar is docked or on screen, and stay while a locked space hides it. Otherwise they
    /// are hidden: the Control Island draws the window's own, and in full screen the menu
    /// bar's reveal has them.
    func updateStandardWindowButtons() {
        let shown = islandController.showsWindowButtons && window?.styleMask.contains(.fullScreen) == false
        for type: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(type)?.isHidden = !shown
        }
        (window?.contentView?.superview as? NSThemeFrame)?.buttonRevealAmount = shown ? 1 : 0
    }

    /// Follows the sidebar on and off screen with the window's buttons.
    func observeSidebarWindowButtons() {
        let islands = islandController
        let changes = Observations { islands.showsWindowButtons }
        observationTasks.append(Task(name: "Show the window's lights with the sidebar") { [weak self] in
            for await _ in changes {
                self?.updateStandardWindowButtons()
            }
        })
    }
}
