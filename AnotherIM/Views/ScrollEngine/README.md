# ChatLayout Thin Wrapper

A minimal SwiftUI wrapper around `ChatLayout` that is intended to sit inside `ConversationScreen`, not replace it.

## What is included

- `ChatLayoutListView`
- `ChatLayoutListController`
- `ChatLayoutListUpdate`
- `ChatLayoutListConfiguration`

## What the wrapper owns

- `UICollectionView`
- `CollectionViewChatLayout`
- bottom anchoring flags
- keyboard/inset snapshot restore
- size-transition snapshot restore
- top-load callback gating
- manual update branches:
  - `reloadAll`
  - `prepend(ids:)`
  - `append(ids:)`
  - `reloadItems(ids:)`
- `scrollToBottomToken`

## What must stay outside

- source of truth for `[Row]`
- merge logic
- pagination state
- `isLoadingOlder`
- decision when to use `.reloadAll` vs `.prepend` vs `.append` vs `.reloadItems`
- keyboard/input-bar height calculation

## Expected contract

1. `Item.id` must be stable and unique.
2. Every structural list change should bump `updateToken`.
3. `prepend(ids:)` and `append(ids:)` must contain the ids of the rows that were newly inserted into `items`.
4. `reloadItems(ids:)` is only valid if the identity order of `items` did not change. If order changed, send `.reloadAll`.
5. `isLoadingOlder` must flip to `true` immediately when `onReachedTop` starts a load.

## Example integration

```swift
ChatLayoutListView(
    items: screenModel.rows,
    update: screenModel.listUpdate,
    updateToken: screenModel.listUpdateToken,
    isLoadingOlder: screenModel.isLoadingOlder,
    contentInsets: screenModel.listInsets,
    scrollToBottomToken: screenModel.scrollToBottomToken,
    alignment: { row in
        row.isOwnMessage ? .trailing : .leading
    },
    onReachedTop: {
        screenModel.requestOlder()
    },
    onIsAtBottomChanged: { isAtBottom in
        screenModel.isAtBottom = isAtBottom
    },
    cellContent: { row in
        ConversationMessageRow(row: row)
    }
)
```

## Recommended outer state

```swift
var rows: [ConversationRow]
var listUpdate: ChatLayoutListUpdate<ConversationRow.ID>
var listUpdateToken: UInt64
var isLoadingOlder: Bool
var isAtBottom: Bool
var listInsets: UIEdgeInsets
var scrollToBottomToken: UInt64
```

## Notes

- `UIHostingConfiguration` is used, so this wrapper targets modern iOS.
- If several updates arrive while the wrapper is busy, they are safely coalesced by falling back to `reloadAll`.
- `ManualAnimator` and `DifferenceKit` are intentionally not included.
