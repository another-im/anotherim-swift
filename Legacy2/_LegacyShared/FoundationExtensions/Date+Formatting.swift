import Foundation

extension Date {
    var unixTsMilliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000).rounded())
    }
}
