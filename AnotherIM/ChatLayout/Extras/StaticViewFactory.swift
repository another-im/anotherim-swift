import UIKit

/// A factory that creates optional contained `UIView`s should conform to this protocol.
@MainActor
protocol StaticViewFactory {
    /// A type of the view to build.
    associatedtype View: UIView

    /// Factory method that will be called by the corresponding container `UIView`
    /// - Parameter bounds: A bounds rect of the container.
    /// - Returns: Build `UIView` instance.
    static func buildView(within bounds: CGRect) -> View?
}

/// Default extension build the `UIView` using its default constructor.
extension StaticViewFactory where Self: UIView {
    /// Default extension build the `UIView` using its default constructor.
    static func buildView(within bounds: CGRect) -> Self? {
        Self(frame: bounds)
    }
}

/// Use this factory to specify that this view should not be build and should be equal to nil within the container.
struct VoidViewFactory: StaticViewFactory {
    /// Nil view placeholder type.
    final class VoidView: UIView {
        @available(*, unavailable, message: "This view can not be instantiated.")
        required init?(coder aDecoder: NSCoder) {
            fatalError("This view can not be instantiated.")
        }

        @available(*, unavailable, message: "This view can not be instantiated.")
        override init(frame: CGRect) {
            fatalError("This view can not be instantiated.")
        }

        @available(*, unavailable, message: "This view can not be instantiated.")
        init() {
            fatalError("This view can not be instantiated.")
        }
    }

    static func buildView(within bounds: CGRect) -> VoidView? {
        nil
    }
}
