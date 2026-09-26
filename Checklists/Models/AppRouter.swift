//
//  AppRouter.swift
//  Checklists
//

import SwiftUI
import Combine

/// Shared sidebar navigation state, lifted out of `RootView` so flows that
/// finish inside a sheet (e.g. importing an order from a vendor's product
/// list) can switch the visible section. `RootView` owns the binding; other
/// views set `selection` to navigate.
@MainActor
final class AppRouter: ObservableObject {
    @Published var selection: SidebarSelection?
}
