import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum QueryInput {
    static let maximumBytes = 1024 * 1024

    static func read(path: String) throws -> Data {
        #if canImport(Darwin) || canImport(Glibc)
        let descriptor = path.withCString { open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC) }
        guard descriptor >= 0 else { throw ValidatorError.invalidInput }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG,
              metadata.st_size >= 0, metadata.st_size <= maximumBytes else { throw ValidatorError.invalidInput }
        var data = Data()
        while true {
            guard let chunk = try handle.read(upToCount: min(64 * 1024, maximumBytes + 1 - data.count)),
                  !chunk.isEmpty else { return data }
            data.append(chunk)
            guard data.count <= maximumBytes else { throw ValidatorError.inputTooLarge }
        }
        #else
        throw ValidatorError.invalidInput
        #endif
    }
}
