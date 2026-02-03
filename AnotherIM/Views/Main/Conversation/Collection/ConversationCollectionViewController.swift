import another_xmpp_swift
import SwiftUI

final class ConversationCollectionViewController: UIViewController {
    // MARK: - Collection View

    private lazy var collectionView: UICollectionView = .init(frame: .zero, collectionViewLayout: chatLayout)
    private lazy var collectionDataSource: ConversationCollectionDataSource = DefaultConversationDataSource()
    private let chatLayout = ChatCollectionViewLayout()

    // MARK: - Dependencies

    private let chatController = DefaultChatController()

    // MARK: - State

    private var pendingCells: [ConversationCell]?
    private var isApplyingInterfaceChange = false
    private var isPerformingBatchUpdate = false
    private var isLoadingPrevious = false
    private var didInitialScrollToBottom = false

    private var keyboardTask: Task<Void, Never>?
    private var loadMessagesTask: Task<Void, Never>?

    private var keyboardOverlap: CGFloat = 0
    private var keyboardSnapshot: ChatLayoutPositionSnapshot?
    private var prependSnapshot: ChatLayoutPositionSnapshot?

    @Binding var needScrollToBottom: (() -> Void)?

    private var isUserInitiatedScrolling: Bool {
        collectionView.isDragging || collectionView.isDecelerating
    }

    var inputHeight: CGFloat = 0 {
        didSet {
            applyContentInsets(animated: false)
        }
    }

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
        keyboardTask?.cancel()
    }

    // MARK: - Life Cycle

    override func viewDidLoad() {
        super.viewDidLoad()

        createCollectionLayout()
        createCollectionAppearance()

        collectionView.dataSource = collectionDataSource
        collectionView.delegate = self
        chatController.delegate = self

        view.addSubview(collectionView)
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        collectionDataSource.prepare(with: collectionView)

        startKeyboardObserver()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        guard isViewLoaded else { return }

        isApplyingInterfaceChange = true
        let snapshot = chatLayout.getContentOffsetSnapshot(from: .bottom)

        coordinator.animate { _ in
            self.collectionView.collectionViewLayout.invalidateLayout()
            self.collectionView.performBatchUpdates(nil)
        } completion: { _ in
            if let snapshot, !self.isUserInitiatedScrolling {
                self.chatLayout.restoreContentOffset(with: snapshot)
            }
            self.isApplyingInterfaceChange = false
            self.flushPendingCellsIfNeeded()
        }

        super.viewWillTransition(to: size, with: coordinator)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyContentInsets(animated: false)
    }

    // MARK: - Setup Collection

    private func createCollectionLayout() {
        chatLayout.settings.interItemSpacing = 8
        chatLayout.settings.interSectionSpacing = 12
        chatLayout.settings.additionalInsets = .init(top: 0, left: 0, bottom: 0, right: 0)

        chatLayout.settings.pinnableItems = .cells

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
        let lastItem = max(0, collectionView.numberOfItems(inSection: 0) - 1)
        return IndexPath(item: lastItem, section: 0)
    }
}

// MARK: - Chat Controller Delegate

extension ConversationCollectionViewController: ChatControllerDelegate {
    func update(with cells: [ConversationCell], isInitial: Bool, requiresIsolatedProcess: Bool) {
        let needsIsolation = (chatLayout.keepContentAtBottomOfVisibleArea == true
            && chatLayout.collectionViewContentSize.height < chatLayout.visibleBounds.height)
            ? true
            : requiresIsolatedProcess

        if isApplyingInterfaceChange || isPerformingBatchUpdate {
            pendingCells = cells
            return
        }

        applyCells(cells, animated: isInitial ? false : !isUserInitiatedScrolling, requiresIsolatedProcess: needsIsolation)
    }

    private func applyCells(_ cells: [ConversationCell], animated: Bool, requiresIsolatedProcess: Bool) {
        guard isViewLoaded else {
            collectionDataSource.cells = cells
            return
        }

        let changeSet = StagedChangeset(source: collectionDataSource.cells, target: cells).flattenIfPossible()
        guard !changeSet.isEmpty else {
            ensureInitialBottom()
            return
        }

        isPerformingBatchUpdate = true

        if requiresIsolatedProcess {
            chatLayout.processOnlyVisibleItemsOnAnimatedBatchUpdates = true
        }

        let perform = {
            self.collectionView.reload(
                using: changeSet,
                interrupt: { _ in false },
                onInterruptedReload: {
                    self.collectionView.reloadData()
                    self.scrollToBottom()
                },
                completion: { [weak self] _ in
                    guard let self else { return }

                    self.chatLayout.processOnlyVisibleItemsOnAnimatedBatchUpdates = false
                    self.isPerformingBatchUpdate = false

                    if let snapshot = self.prependSnapshot, !self.isUserInitiatedScrolling {
                        self.prependSnapshot = nil
                        self.chatLayout.restoreContentOffset(with: snapshot)
                    }

                    self.ensureInitialBottom()
                    self.flushPendingCellsIfNeeded()
                },
                setData: { data in
                    self.collectionDataSource.cells = data
                }
            )
        }

        if animated {
            perform()
        } else {
            UIView.performWithoutAnimation(perform)
        }
    }

    func prepareForSendingMessage() {
        scrollToBottom()
    }
}

// MARK: - Scroll View Delegate

extension ConversationCollectionViewController: UIScrollViewDelegate {
    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        guard !isUserInitiatedScrolling, let snapshot = keyboardSnapshot else { return }
        keyboardSnapshot = nil
        isApplyingInterfaceChange = false
        chatLayout.restoreContentOffset(with: snapshot)
        flushPendingCellsIfNeeded()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isLoadingPrevious, !isUserInitiatedScrolling || scrollView.isDragging else { return }

        if scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + scrollView.bounds.height {
            loadPreviousMessages()
        }
    }

    private func loadPreviousMessages() {
        guard !isLoadingPrevious else { return }

        isLoadingPrevious = true
        loadMessagesTask?.cancel()

        prependSnapshot = chatLayout.getContentOffsetSnapshot(from: .top)

        loadMessagesTask = Task { [weak self] in
            guard let self else { return }
            await chatController.loadPreviousMessages()
            self.isLoadingPrevious = false
        }
    }

    func scrollToBottom(completion: (() -> Void)? = nil) {
        guard collectionView.numberOfItems(inSection: 0) > 0 else {
            completion?()
            return
        }

        collectionView.layoutIfNeeded()

        let lastItemIndex = max(0, collectionView.numberOfItems(inSection: 0) - 1)
        let lastIndexPath = IndexPath(item: lastItemIndex, section: 0)
        let snapshot = ChatLayoutPositionSnapshot(indexPath: lastIndexPath, edge: .bottom)

        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseInOut]) {
            self.chatLayout.restoreContentOffset(with: snapshot)
            self.collectionView.layoutIfNeeded()
        } completion: { _ in
            completion?()
        }
    }

    private func applyContentInsets(
        animated: Bool,
        duration: TimeInterval = 0.25,
        curve: UIView.AnimationCurve = .easeInOut
    ) {
        let targetBottomInset = keyboardOverlap + inputHeight + UIConstants.defaultPadding

        guard collectionView.contentInset.bottom != targetBottomInset else { return }

        let snapshot = chatLayout.getContentOffsetSnapshot(from: .bottom)

        isApplyingInterfaceChange = true

        let changes = {
            self.collectionView.contentInset.bottom = targetBottomInset
            self.collectionView.verticalScrollIndicatorInsets.bottom = targetBottomInset
            self.collectionView.performBatchUpdates(nil)
            self.collectionView.layoutIfNeeded()
        }

        let finish = {
            if let snapshot, !self.isUserInitiatedScrolling {
                self.chatLayout.restoreContentOffset(with: snapshot)
            }
            self.isApplyingInterfaceChange = false
            self.flushPendingCellsIfNeeded()
        }

        if animated {
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: animationOptions(for: curve),
                animations: changes,
                completion: { _ in
                    finish()
                }
            )
        } else {
            UIView.performWithoutAnimation {
                changes()
            }
            finish()
        }
    }

    private func animationOptions(for curve: UIView.AnimationCurve) -> UIView.AnimationOptions {
        switch curve {
        case .easeInOut: return [.curveEaseInOut]
        case .easeIn: return [.curveEaseIn]
        case .easeOut: return [.curveEaseOut]
        case .linear: return [.curveLinear]
        @unknown default: return [.curveEaseInOut]
        }
    }
}

// MARK: - Pending updates

extension ConversationCollectionViewController {
    private func flushPendingCellsIfNeeded() {
        guard
            !isApplyingInterfaceChange,
            !isPerformingBatchUpdate,
            let pendingCells
        else { return }

        self.pendingCells = nil
        applyCells(pendingCells, animated: !isUserInitiatedScrolling, requiresIsolatedProcess: false)
    }

    private func ensureInitialBottom() {
        guard !didInitialScrollToBottom else { return }
        guard collectionView.numberOfItems(inSection: 0) > 0 else { return }

        collectionView.layoutIfNeeded()

        let lastItemIndex = max(0, collectionView.numberOfItems(inSection: 0) - 1)
        let lastIndexPath = IndexPath(item: lastItemIndex, section: 0)
        let snapshot = ChatLayoutPositionSnapshot(indexPath: lastIndexPath, edge: .bottom)

        chatLayout.restoreContentOffset(with: snapshot)
        didInitialScrollToBottom = true
    }
}

// MARK: - Keyboard Listener

extension ConversationCollectionViewController {
    private func startKeyboardObserver() {
        let observer = KeyboardListener()

        keyboardTask = Task { [weak self] in
            guard let self else { return }

            for await event in observer.events() {
                guard let window = view.window else { continue }

                let keyboardInWindow = window.convert(event.endFrame, from: nil)
                let keyboardInCollection = collectionView.convert(keyboardInWindow, from: window)

                let intersection = collectionView.bounds.intersection(keyboardInCollection)
                let rawOverlap = max(0, intersection.height)

                let behavior = collectionView.contentInsetAdjustmentBehavior
                let safeBottom = collectionView.safeAreaInsets.bottom

                let effectiveOverlap: CGFloat
                switch behavior {
                case .automatic, .always:
                    effectiveOverlap = max(0, rawOverlap - safeBottom)

                case .never, .scrollableAxes:
                    effectiveOverlap = rawOverlap

                @unknown default:
                    effectiveOverlap = max(0, rawOverlap - safeBottom)
                }

                keyboardOverlap = effectiveOverlap

                applyContentInsets(
                    animated: true,
                    duration: event.duration,
                    curve: event.curve
                )
            }
        }
    }
}

// MARK: - Gesture Recognizer

extension ConversationCollectionViewController: UIGestureRecognizerDelegate {
    @objc private func handleCollectionTap() {
        UIApplication.shared.sendAction(#selector(UIApplication.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
