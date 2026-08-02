//
//  RelatedItemFilePresenter.swift
//  Jedit-open
//

//
//  This file is part of Jedit-open.
//  Copyright (C) 2025 Satoshi Matsumoto
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program. If not, see <https://www.gnu.org/licenses/>.
//

import Cocoa

/// sandbox の「関連ファイル (related items)」アクセス用の file presenter。
///
/// ユーザが開いたファイル (`primaryPresentedItemURL`) と同じ名前で拡張子だけが違う
/// ファイル (`presentedItemURL`) に対して、保存パネルを出さずに読み書きするために使う。
/// 成立条件は次の 3 つで、いずれか一つでも欠けると 513 (アクセス権がありません) になる。
///
/// 1. Info.plist の `CFBundleDocumentTypes` で、対象の拡張子を持つ書類タイプに
///    `NSIsRelatedItemType` を `true` で宣言していること (role は Editor)
/// 2. このオブジェクトを `NSFileCoordinator.addFilePresenter(_:)` で登録していること
/// 3. 最初の書き込みを、この presenter を渡した NSFileCoordinator の調整下で行うこと
///
/// 付与されたアクセス権は presenter を登録している間だけ有効なため、対象ファイルを
/// 使い終わる (書類を閉じる) まで `removeFilePresenter` してはならない。
final class RelatedItemFilePresenter: NSObject, NSFilePresenter {

    /// ユーザ操作でアクセス権を得ている元ファイル (例: foo.rtf)
    let primaryPresentedItemURL: URL?

    /// 関連ファイルとしてアクセスしたいファイル (例: foo.rtfd)
    private(set) var presentedItemURL: URL?

    let presentedItemOperationQueue: OperationQueue = .main

    init(primaryItemURL: URL, relatedItemURL: URL) {
        self.primaryPresentedItemURL = primaryItemURL
        self.presentedItemURL = relatedItemURL
        super.init()
    }

    func presentedItemDidMove(to newURL: URL) {
        presentedItemURL = newURL
    }
}
