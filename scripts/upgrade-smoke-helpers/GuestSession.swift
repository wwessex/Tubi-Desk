import Darwin

let tubiDeskBundle = "com.williamwessex.tubidesk"

func fail(_ message: String, code: Int32) -> Never {
    fputs(message + "\n", stderr)
    exit(code)
}

func requireGuestSession() {
    var size = 0
    guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else {
        fail("Cannot identify the macOS guest.", code: 2)
    }
    var model = [CChar](repeating: 0, count: size)
    guard sysctlbyname("hw.model", &model, &size, nil, 0) == 0,
          String(decoding: model.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self).hasPrefix("VirtualMac") else {
        fail("This helper requires an isolated macOS virtual machine.", code: 2)
    }

    var console = stat()
    guard geteuid() != 0, stat("/dev/console", &console) == 0, console.st_uid == geteuid() else {
        fail("Run this helper as the guest account signed in to the desktop.", code: 2)
    }
}
