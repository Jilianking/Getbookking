//
//  AppIconBadge.swift
//  The number on the app icon: conversations the person hasn't read plus new booking requests.
//  The server sends the same number with each push (functions/unreadBadge.js) so it is right while
//  the app is closed; the app sets it whenever the count changes and when it opens.
//

import Foundation
import UserNotifications

enum AppIconBadge {
    static func set(_ count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(max(0, count)) { _ in }
    }
}

extension Array where Element == SmsThreadSummary {
    /// The conversations this person sees in Messages: the studio inbox for the owner and managers,
    /// their own line for a teammate. Hidden ones stay out until a newer message arrives.
    func visibleInbox(access: EffectiveTeamAccess, currentUserUid: String?) -> [SmsThreadSummary] {
        let inbox = filter { !$0.isHiddenFromInbox }
        if access.isOwner || access.accessRole == .manager {
            // Studio inbox only: personal-line texts stay with that teammate.
            return inbox.filter(\.isStudioLine)
        }
        if access.usesOwnSms, let uid = currentUserUid {
            return inbox.filter { summary in
                guard let assigned = summary.assignedMemberUid else { return false }
                return assigned == uid
            }
        }
        return []
    }
}
