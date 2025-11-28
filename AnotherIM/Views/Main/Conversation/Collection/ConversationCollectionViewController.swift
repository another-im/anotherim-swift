import another_xmpp_swift
import DifferenceKit
import SwiftUI

final class ConversationCollectionViewController: UIViewController {
    // MARK: - Collection View

    private lazy var collectionView: UICollectionView = .init(frame: .zero, collectionViewLayout: chatLayout)
    private lazy var collectionDataSource: ConversationCollectionDataSource = DefaultConversationDataSource(swipeNotifier: swipeNotifier)
    private let chatLayout = ChatCollectionViewLayout()

    // MARK: - Actions

    private enum InterfaceActions {
        case changingKeyboardFrame
        case changingContentInsets
        case changingFrameSize
        case scrollingToTop
        case scrollingToBottom
        case updatingCollectionInIsolation
    }

    private enum ControllerActions {
        case loadingMessages
        case updatingCollection
    }

    private enum ReactionTypes {
        case delayedUpdate
    }

    private var currentInterfaceActions: SetActor<Set<InterfaceActions>, ReactionTypes> = SetActor()
    private var currentControllerActions: SetActor<Set<ControllerActions>, ReactionTypes> = SetActor()

    // MARK: - Swipe

    private let swipeNotifier = SwipeNotifier()

    // MARK: - Scroll

    private let chatController = DefaultChatController()
    private var animator: ManualAnimator?
    private var loadMessagesTask: Task<Void, Never>?

    private var isUserInitiatedScrolling: Bool {
        collectionView.isDragging || collectionView.isDecelerating
    }

    var inputHeight: CGFloat = 0 {
        didSet {
            updateBottomInset(with: oldValue)
        }
    }

    @Binding var needScrollToBottom: (() -> Void)?

    // MARK: - Gestures

    private lazy var tapToDismissKeyboardGesture: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleCollectionTap))
        tap.cancelsTouchesInView = false
        return tap
    }()

    // MARK: - Initialization

    init(
        needScrollToBottom: Binding<(() -> Void)?>
    ) {
        _needScrollToBottom = needScrollToBottom
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        loadMessagesTask?.cancel()
    }

    // MARK: - Life Cycle

    override func viewDidLoad() {
        super.viewDidLoad()

        createCollectionLayout()
        createCollectionAppearance()

        collectionView.dataSource = collectionDataSource
        collectionView.delegate = self
        chatController.delegate = self

        createCollectionConstraints()

        collectionDataSource.prepare(with: collectionView)
        currentControllerActions.options.insert(.loadingMessages)

        KeyboardListener.shared.add(delegate: self)
        collectionView.addGestureRecognizer(tapToDismissKeyboardGesture)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        guard isViewLoaded else { return }

        currentInterfaceActions.options.insert(.changingFrameSize)
        let positionSnapshot = chatLayout.getContentOffsetSnapshot(from: .bottom)
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.setNeedsLayout()

        coordinator.animate { _ in
            self.collectionView.collectionViewLayout.invalidateLayout()
            self.collectionView.performBatchUpdates(nil)
        } completion: { _ in
            if let positionSnapshot, !self.isUserInitiatedScrolling {
                self.chatLayout.restoreContentOffset(with: positionSnapshot)
            }
            self.collectionView.collectionViewLayout.invalidateLayout()
            self.currentInterfaceActions.options.remove(.changingFrameSize)
        }

        super.viewWillTransition(to: size, with: coordinator)
    }

    // MARK: - Setup Collection

    private func createCollectionLayout() {
        chatLayout.settings.interItemSpacing = 8
        chatLayout.settings.interSectionSpacing = 12
        chatLayout.settings.additionalInsets = .init(top: 0, left: 0, bottom: UIConstants.defaultPadding, right: 0)

        chatLayout.keepContentOffsetAtBottomOnBatchUpdates = true
        chatLayout.processOnlyVisibleItemsOnAnimatedBatchUpdates = true
        chatLayout.keepContentAtBottomOfVisibleArea = true

        chatLayout.delegate = collectionDataSource
    }

    private func createCollectionAppearance() {
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false

        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .always
        collectionView.automaticallyAdjustsScrollIndicatorInsets = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.contentAlignmentPoint = .init(x: 0, y: 1)

        collectionView.isPrefetchingEnabled = true
        collectionView.selfSizingInvalidation = .enabled
    }

    // MARK: - Setup Subviews

    private func createCollectionConstraints() {
        view.addSubview(collectionView)

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.frame = view.bounds

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        ])
    }
}

// MARK: - Collection View Delegate

extension ConversationCollectionViewController: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, didEndDisplaying _: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard indexPath == getNewestMessageIndexPath() else { return }
        needScrollToBottom = { [weak self] in
            self?.scrollToBottom()
        }
    }

    func collectionView(_: UICollectionView, willDisplay _: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard indexPath == getNewestMessageIndexPath() else { return }
        needScrollToBottom = nil
    }

    private func getNewestMessageIndexPath() -> IndexPath {
        let newestSection = collectionView.numberOfSections - 1
        let newestCell = collectionView.numberOfItems(inSection: newestSection) - 1
        return IndexPath(row: newestCell, section: newestSection)
    }
}

// MARK: - Chat Controller Delegate

extension ConversationCollectionViewController: ChatControllerDelegate {
    func update(with sections: [ConversationSection], isInitial: Bool, requiresIsolatedProcess: Bool) {
        // if `chatLayout.keepContentAtBottomOfVisibleArea` is enabled and content size is actually smaller than the visible size - it is better to process each batch update
        // in isolation. Example: If you insert a cell animatingly and then reload some cell - the reload animation will appear on top of the insertion animation.
        // Basically everytime you see any animation glitches - process batch updates in isolation.
        let requiresIsolatedProcess = chatLayout.keepContentAtBottomOfVisibleArea == true && chatLayout.collectionViewContentSize.height < chatLayout.visibleBounds.height ? true : requiresIsolatedProcess
        processUpdates(
            with: sections,
            animated: isInitial ? true : !isUserInitiatedScrolling,
            requiresIsolatedProcess: requiresIsolatedProcess
        )
    }

    private func processUpdates(
        with sections: [ConversationSection],
        animated: Bool = true,
        requiresIsolatedProcess: Bool
    ) {
        guard isViewLoaded else {
            collectionDataSource.sections = sections
            return
        }

        guard currentInterfaceActions.options.isEmpty else {
            let reaction = SetActor<Set<InterfaceActions>, ReactionTypes>.Reaction(
                type: .delayedUpdate,
                action: .onEmpty,
                executionType: .once,
                actionBlock: { [weak self] in
                    guard let self else { return }
                    processUpdates(with: sections, animated: animated, requiresIsolatedProcess: requiresIsolatedProcess)
                }
            )
            currentInterfaceActions.add(reaction: reaction)
            return
        }

        func process() {
            // If there is a big amount of changes, it is better to move that calculation out of the main thread.
            // Here is on the main thread for the simplicity.
            let changeSet = StagedChangeset(source: collectionDataSource.sections, target: sections).flattenIfPossible()
            guard !changeSet.isEmpty else { return }

            if requiresIsolatedProcess {
                chatLayout.processOnlyVisibleItemsOnAnimatedBatchUpdates = true
                currentInterfaceActions.options.insert(.updatingCollectionInIsolation)
            }
            currentControllerActions.options.insert(.updatingCollection)
            collectionView.reload(
                using: changeSet,
                interrupt: { changeSet in
                    !changeSet.sectionInserted.isEmpty
                },
                onInterruptedReload: {
                    guard let lastSection = sections.last else {
                        self.collectionView.reloadData()
                        return
                    }
                    let positionSnapshot = ChatLayoutPositionSnapshot(indexPath: IndexPath(item: lastSection.cells.count - 1, section: sections.count - 1), edge: .bottom)
                    self.collectionView.reloadData()
                    // We want so that user on reload appeared at the very bottom of the layout
                    self.chatLayout.restoreContentOffset(with: positionSnapshot)
                },
                completion: { [weak self] _ in
                    guard let self else { return }
                    Task { @MainActor in
                        chatLayout.processOnlyVisibleItemsOnAnimatedBatchUpdates = false
                        if requiresIsolatedProcess {
                            currentInterfaceActions.options.remove(.updatingCollectionInIsolation)
                        }
                        currentControllerActions.options.remove(.updatingCollection)
                        currentControllerActions.options.remove(.loadingMessages)
                    }
                },
                setData: { data in
                    self.collectionDataSource.sections = data
                }
            )
        }

        if animated {
            process()
        } else {
            UIView.performWithoutAnimation {
                process()
            }
        }
    }

    func prepareForSendingMessage() {
        scrollToBottom()
    }
}

// MARK: - Scroll View Delegate

extension ConversationCollectionViewController: UIScrollViewDelegate {
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        guard
            scrollView.contentSize.height > 0,
            !currentInterfaceActions.options.contains(.scrollingToTop),
            !currentInterfaceActions.options.contains(.scrollingToBottom)
        else {
            return false
        }
        // Blocking the call of loadPreviousMessages() as UIScrollView behaves the way that it will scroll to the top even if we keep adding
        // content there and keep changing the content offset until it actually reaches the top. So instead we wait until it reaches the top and initiate
        // the loading after.
        currentInterfaceActions.options.insert(.scrollingToTop)
        return true
    }

    func scrollViewDidScrollToTop(_: UIScrollView) {
        guard !currentControllerActions.options.contains(.loadingMessages) else { return }
        currentInterfaceActions.options.remove(.scrollingToTop)
        loadPreviousMessages()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if currentControllerActions.options.contains(.updatingCollection), collectionView.isDragging {
            // Interrupting current update animation if user starts to scroll while batchUpdate is performed. It helps to
            // avoid presenting blank area if user scrolls out of the animation rendering area.
            // TODO: - Check this bug
            // UIView.performWithoutAnimation {
            //    self.collectionView.performBatchUpdates({}, completion: { _ in
            //        let context = ChatLayoutInvalidationContext()
            //        context.invalidateLayoutMetrics = false
            //        self.collectionView.collectionViewLayout.invalidateLayout(with: context)
            //    })
            // }
        }
        guard
            !currentControllerActions.options.contains(.loadingMessages),
            !currentInterfaceActions.options.contains(.scrollingToTop),
            !currentInterfaceActions.options.contains(.scrollingToBottom)
        else {
            return
        }

        if scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top {
            loadPreviousMessages()
        }
    }

    private func loadPreviousMessages() {
        loadMessagesTask?.cancel()
        
        // Blocking the potential multiple call of that function as during the content invalidation the contentOffset of the UICollectionView can change
        // in any way so it may trigger another call of that function and lead to unexpected behaviour/animation
        currentControllerActions.options.insert(.loadingMessages)
        
        loadMessagesTask = Task {
            guard !Task.isCancelled else { return }
            await chatController.loadPreviousMessages()
        }
    }

    func scrollToBottom(completion: (() -> Void)? = nil) {
        let contentOffsetAtBottom = CGPoint(
            x: collectionView.contentOffset.x,
            y: chatLayout.collectionViewContentSize.height - collectionView.frame.height + collectionView.adjustedContentInset.bottom
        )

        guard contentOffsetAtBottom.y > collectionView.contentOffset.y else {
            completion?()
            return
        }

        let initialOffset = collectionView.contentOffset.y
        let delta = contentOffsetAtBottom.y - initialOffset
        if abs(delta) > chatLayout.visibleBounds.height {
            // See: https://dasdom.dev/posts/scrolling-a-collection-view-with-custom-duration/
            animator = ManualAnimator()
            animator?.animate(duration: TimeInterval(0.25), curve: .easeInOut) { [weak self] percentage in
                guard let self else { return }
                collectionView.contentOffset = CGPoint(x: collectionView.contentOffset.x, y: initialOffset + (delta * percentage))
                if percentage == 1.0 {
                    animator = nil
                    guard let lastSection = collectionDataSource.sections.last else {
                        collectionView.reloadData()
                        return
                    }

                    let positionSnapshot = ChatLayoutPositionSnapshot(
                        indexPath: IndexPath(item: lastSection.cells.count - 1, section: collectionDataSource.sections.count - 1),
                        edge: .bottom
                    )
                    chatLayout.restoreContentOffset(with: positionSnapshot)

                    self.currentInterfaceActions.options.remove(.scrollingToBottom)
                    completion?()
                }
            }
        } else {
            currentInterfaceActions.options.insert(.scrollingToBottom)
            UIView.animate(withDuration: 0.25, animations: { [weak self] in
                self?.collectionView.setContentOffset(contentOffsetAtBottom, animated: true)
            }, completion: { [weak self] _ in
                self?.currentInterfaceActions.options.remove(.scrollingToBottom)
                completion?()
            })
        }
    }

    private func updateBottomInset(with oldInset: CGFloat) {
        let difference: CGFloat = inputHeight - oldInset
        let additionalInset: CGFloat = difference > 0 ? 0 : UIConstants.defaultPadding

        collectionView.contentInset.bottom += difference
        collectionView.contentOffset.y += difference + additionalInset
    }
}

// MARK: - Keyboard Listener Delegate

extension ConversationCollectionViewController: @preconcurrency KeyboardListenerDelegate {
    func keyboardWillChangeFrame(info: KeyboardInfo) {
        guard
            !currentInterfaceActions.options.contains(.changingFrameSize),
            let window = collectionView.window
        else {
            return
        }

        let keyboardFrame = window.convert(info.frameEnd, to: view)
        let collectionFrameInWindow = collectionView.convert(collectionView.bounds, to: window)

        guard keyboardFrame.minY >= 0 else { return }
        let overlap = max(0, collectionFrameInWindow.maxY - keyboardFrame.minY - collectionView.safeAreaInsets.bottom)
        let newBottomInset = overlap + inputHeight

        guard collectionView.contentInset.bottom != newBottomInset else { return }
        currentInterfaceActions.options.insert(.changingKeyboardFrame)
        let positionSnapshot = chatLayout.getContentOffsetSnapshot(from: .bottom)
        currentInterfaceActions.options.insert(.changingContentInsets)

        UIView.animate(withDuration: info.animationDuration, animations: {
            self.collectionView.performBatchUpdates({
                self.collectionView.contentInset.bottom = newBottomInset
                self.collectionView.verticalScrollIndicatorInsets.bottom = newBottomInset
            }, completion: nil)

            if let positionSnapshot, !self.isUserInitiatedScrolling {
                self.chatLayout.restoreContentOffset(with: positionSnapshot)
            }
        }, completion: { _ in
            self.currentInterfaceActions.options.remove(.changingContentInsets)
        })
    }

    func keyboardDidChangeFrame(info _: KeyboardInfo) {
        guard currentInterfaceActions.options.contains(.changingKeyboardFrame) else { return }
        currentInterfaceActions.options.remove(.changingKeyboardFrame)
    }
}

// MARK: - Gesture Recognizer

extension ConversationCollectionViewController: UIGestureRecognizerDelegate {
    @objc private func handleCollectionTap() {
        UIApplication.shared.sendAction(#selector(UIApplication.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
