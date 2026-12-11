//
//  OperationsSplitTest.swift
//  Chat
//
//  Created by Harjot Singh on 11/12/2026.
//

import SwiftUI
import Testing
import XCTest

@testable import ExyteChat

// UIList applies delete operations in a batch update that starts from the old sections
// and insert operations in a batch update that ends with the new sections,
// so their section indices must point into those arrays
struct OperationsSplitTest {
    typealias ConcreteChatView = ChatView<EmptyView, EmptyView, DefaultMessageMenuAction>
    typealias SplitInfo = UIList<EmptyView>.SplitInfo

    let romeo = User(id: "romeo", name: "Romeo Montague", avatarURL: nil, isCurrentUser: true)

    let monday = try! Date.iso8601Date.parse("2025-01-27")
    let tuesday = try! Date.iso8601Date.parse("2025-01-28")

    func sections(_ messages: [Message]) -> [MessagesSection] {
        ConcreteChatView.mapMessages(messages, chatType: .conversation, replyMode: .quote)
    }

    @Test("Row deletes use old section indices when a newer section is deleted")
    func deletedRowUsesOldSectionIndex() {
        let mondayEarlier = Message(id: "mondayEarlier", user: romeo, createdAt: monday)
        let mondayLater = Message(
            id: "mondayLater", user: romeo, createdAt: Date(timeInterval: 1, since: monday))
        let tuesdayMessage = Message(id: "tuesday", user: romeo, createdAt: tuesday)

        // [tuesday: [tuesday], monday: [mondayLater, mondayEarlier]] -> [monday: [mondayEarlier]]
        let splitInfo = SplitInfo.operationsSplit(
            oldSections: sections([mondayEarlier, mondayLater, tuesdayMessage]),
            newSections: sections([mondayEarlier]))

        #expect(
            splitInfo.deleteOperations.map(\.description) == [
                "deleteSection 0", "delete section 1 row 0",
            ])
        #expect(splitInfo.insertOperations.isEmpty)
    }

    @Test("Row inserts use new section indices when a newer section is inserted")
    func insertedRowUsesNewSectionIndex() {
        let mondayEarlier = Message(id: "mondayEarlier", user: romeo, createdAt: monday)
        let mondayLater = Message(
            id: "mondayLater", user: romeo, createdAt: Date(timeInterval: 1, since: monday))
        let tuesdayMessage = Message(id: "tuesday", user: romeo, createdAt: tuesday)

        // [monday: [mondayEarlier]] -> [tuesday: [tuesday], monday: [mondayLater, mondayEarlier]]
        let splitInfo = SplitInfo.operationsSplit(
            oldSections: sections([mondayEarlier]),
            newSections: sections([mondayEarlier, mondayLater, tuesdayMessage]))

        #expect(splitInfo.deleteOperations.isEmpty)
        #expect(
            splitInfo.insertOperations.map(\.description) == [
                "insertSection 0", "insert section 1 row 0",
            ])
    }

    @Test("Row changes in a single section use that section's index")
    func rowChangesInSingleSectionUseItsIndex() {
        let mondayEarlier = Message(id: "mondayEarlier", user: romeo, createdAt: monday)
        let mondayLater = Message(
            id: "mondayLater", user: romeo, createdAt: Date(timeInterval: 1, since: monday))
        let mondayLatest = Message(
            id: "mondayLatest", user: romeo, createdAt: Date(timeInterval: 2, since: monday))
        let tuesdayMessage = Message(id: "tuesday", user: romeo, createdAt: tuesday)

        // tuesday stays, monday: [mondayLater, mondayEarlier] -> [mondayLatest, mondayEarlier]
        let splitInfo = SplitInfo.operationsSplit(
            oldSections: sections([mondayEarlier, mondayLater, tuesdayMessage]),
            newSections: sections([mondayEarlier, mondayLatest, tuesdayMessage]))

        #expect(splitInfo.deleteOperations.map(\.description) == ["delete section 1 row 0"])
        #expect(splitInfo.insertOperations.map(\.description) == ["insert section 1 row 0"])
    }
}

// replays the operations on a real UITableView in the same four batch updates as
// UIList.applyOperations, so UIKit checks every index against the data source; XCTest is used
// here because it reports UIKit's NSInternalInconsistencyException as a failure instead of crashing
final class OperationsSplitTableViewTest: XCTestCase {
    typealias ConcreteChatView = ChatView<EmptyView, EmptyView, DefaultMessageMenuAction>
    typealias SplitInfo = UIList<EmptyView>.SplitInfo

    let romeo = User(id: "romeo", name: "Romeo Montague", avatarURL: nil, isCurrentUser: true)

    let monday = try! Date.iso8601Date.parse("2025-01-27")
    let tuesday = try! Date.iso8601Date.parse("2025-01-28")

    @MainActor
    func testDeletingNewerSectionAndOlderRow() {
        let mondayEarlier = Message(id: "mondayEarlier", user: romeo, createdAt: monday)
        let mondayLater = Message(
            id: "mondayLater", user: romeo, createdAt: Date(timeInterval: 1, since: monday))
        let tuesdayMessage = Message(id: "tuesday", user: romeo, createdAt: tuesday)

        replay(from: [mondayEarlier, mondayLater, tuesdayMessage], to: [mondayEarlier])
    }

    @MainActor
    func testInsertingNewerSectionAndOlderRow() {
        let mondayEarlier = Message(id: "mondayEarlier", user: romeo, createdAt: monday)
        let mondayLater = Message(
            id: "mondayLater", user: romeo, createdAt: Date(timeInterval: 1, since: monday))
        let tuesdayMessage = Message(id: "tuesday", user: romeo, createdAt: tuesday)

        replay(from: [mondayEarlier], to: [mondayEarlier, mondayLater, tuesdayMessage])
    }

    @MainActor
    private func replay(from oldMessages: [Message], to newMessages: [Message]) {
        let oldSections = ConcreteChatView.mapMessages(
            oldMessages, chatType: .conversation, replyMode: .quote)
        let newSections = ConcreteChatView.mapMessages(
            newMessages, chatType: .conversation, replyMode: .quote)
        let splitInfo = SplitInfo.operationsSplit(
            oldSections: oldSections, newSections: newSections)

        let dataSource = SectionsDataSource(sections: oldSections)
        let tableView = UITableView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        tableView.dataSource = dataSource
        tableView.reloadData()
        tableView.layoutIfNeeded()

        let steps = [
            (splitInfo.appliedDeletes, splitInfo.deleteOperations),
            (splitInfo.appliedDeletesSwapsAndEdits, splitInfo.swapOperations),
            (splitInfo.appliedDeletesSwapsAndEdits, splitInfo.editOperations),
            (newSections, splitInfo.insertOperations),
        ]
        for (sections, operations) in steps {
            tableView.performBatchUpdates {
                dataSource.sections = sections
                for operation in operations {
                    apply(operation, to: tableView)
                }
            }
        }

        let rowCounts = (0..<tableView.numberOfSections).map {
            tableView.numberOfRows(inSection: $0)
        }
        XCTAssertEqual(rowCounts, newSections.map { $0.rows.count })
    }

    // same as UIList.applyOperation, without the last read indicator
    @MainActor
    private func apply(_ operation: UIList<EmptyView>.Operation, to tableView: UITableView) {
        switch operation {
        case .deleteSection(let section):
            tableView.deleteSections([section], with: .automatic)
        case .insertSection(let section):
            tableView.insertSections([section], with: .top)
        case .delete(let section, let row):
            tableView.deleteRows(at: [IndexPath(row: row, section: section)], with: .top)
        case .insert(let section, let row):
            tableView.insertRows(at: [IndexPath(row: row, section: section)], with: .top)
        case .swap(let section, let rowFrom, let rowTo):
            tableView.deleteRows(at: [IndexPath(row: rowFrom, section: section)], with: .top)
            tableView.insertRows(at: [IndexPath(row: rowTo, section: section)], with: .top)
        case .edit(let section, let row):
            tableView.reconfigureRows(at: [IndexPath(row: row, section: section)])
        case .editChangingHeight(let section, let row):
            tableView.reloadRows(at: [IndexPath(row: row, section: section)], with: .automatic)
        }
    }
}

private final class SectionsDataSource: NSObject, UITableViewDataSource {
    var sections: [MessagesSection]

    init(sections: [MessagesSection]) {
        self.sections = sections
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
    }
}
