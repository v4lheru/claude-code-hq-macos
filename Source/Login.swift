import AppKit

// Wait for Launch Services' existing instance, or open the installed app once.
// Removing the job stops the waiter, leaving HQ available for a normal Quit.
struct LoginAgent {
    static let label = "dev.v4lheru.claudecodehq.login"
    let home:URL
    let app:URL
    private var domain:String { "gui/\(getuid())" }
    var file:URL { home.appendingPathComponent("Library/LaunchAgents/\(Self.label).plist") }
    init(home:URL=FileManager.default.homeDirectoryForCurrentUser, app:URL=Bundle.main.bundleURL) {
        self.home=home
        self.app=app.standardizedFileURL
    }
    var installed:Bool {
        let folder=app.deletingLastPathComponent().path
        return app.pathExtension=="app" && (folder=="/Applications" || folder==home.appendingPathComponent("Applications").path)
    }
    var plist:[String:Any] {
        ["Label":Self.label, "ProgramArguments":["/usr/bin/open","-g","-W",app.path],
         "RunAtLoad":true, "LimitLoadToSessionType":"Aqua", "ThrottleInterval":5,
         "KeepAlive":["PathState":[app.appendingPathComponent("Contents/MacOS/ClaudeCodeHQ").path:true]]]
    }
    func run(_ arguments:[String])->Bool {
        let p=Process()
        p.executableURL=URL(fileURLWithPath:"/bin/launchctl")
        p.arguments=arguments
        p.standardError=FileHandle.nullDevice
        p.standardOutput=FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus==0 }
        catch {return false}
    }
    var loaded:Bool { run(["print",domain+"/"+Self.label]) }
    func setEnabled(_ enabled:Bool) throws {
        let fm=FileManager.default
        let present=fm.fileExists(atPath:file.path)
        if present {
            let attrs=try fm.attributesOfItem(atPath:file.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  attrs[.ownerAccountID] as? UInt32 == getuid(),
                  let previous=try PropertyListSerialization.propertyList(from:Data(contentsOf:file),format:nil) as? [String:Any],
                  previous["Label"] as? String == Self.label,
                  let args=previous["ProgramArguments"] as? [String],
                  args.count==4, Array(args.prefix(3))==["/usr/bin/open","-g","-W"] else {throw CocoaError(.fileWriteNoPermission)}
        }
        if loaded {
            guard present,run(["bootout",domain+"/"+Self.label]) else {throw CocoaError(.fileWriteUnknown)}
        }
        if enabled {
            guard installed else {throw CocoaError(.fileNoSuchFile)}
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            let bytes=try PropertyListSerialization.data(fromPropertyList:plist,format:.xml,options:0)
            try bytes.write(to:file,options:.atomic)
            guard run(["bootstrap",domain,file.path]) && loaded else {throw CocoaError(.fileWriteUnknown)}
        } else if present {
            try fm.removeItem(at:file)
        }
    }
}

extension Controller {
    func configureLogin() {
        let manager=LoginAgent()
        guard manager.installed else {return}
        if manager.loaded {setLoginState(true);return}
        if UserDefaults.standard.object(forKey:"keepRunning")==nil {
            changeLogin(true)
        }
    }

    func setLoginState(_ enabled:Bool) {
        keepRunning=enabled
        statusMenu.items.last?.title=enabled ? "Restart Claude Code HQ" : "Quit Claude Code HQ"
    }

    func changeLogin(_ enabled:Bool) {
        let manager=LoginAgent()
        do {
            try manager.setEnabled(enabled)
            UserDefaults.standard.set(enabled,forKey:"keepRunning")
            setLoginState(enabled)
        } catch {
            setLoginState(manager.loaded)
            let alert=NSAlert()
            alert.messageText="Couldn’t change login startup"
            alert.informativeText=manager.installed ? "Check System Settings → General → Login Items & Extensions and allow HQ to run in the background." : "Move Claude Code HQ to Applications and reopen it first."
            alert.window.level = .modalPanel
            alert.runModal()
        }
    }
}
