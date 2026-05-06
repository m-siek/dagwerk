//
//  LoginView.swift
//  Checklists
//

import SwiftUI
import CoreData

struct LoginView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var lang: LanguageManager
    @EnvironmentObject private var session: Session

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \AppUser.displayName, ascending: true)],
        predicate: NSPredicate(format: "passwordHash != nil"),
        animation: .default)
    private var users: FetchedResults<AppUser>

    @State private var selectedUser: AppUser?
    @State private var password: String = ""
    @State private var error: String?

    @FocusState private var passwordFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 24) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                Text(L("app.title", lang))
                    .font(.largeTitle.bold())
                Form {
                    Section(L("auth.login.user", lang)) {
                        Picker(L("auth.login.user", lang),
                               selection: $selectedUser) {
                            Text("—").tag(AppUser?.none)
                            ForEach(users) { user in
                                Text(user.displayName ?? "").tag(AppUser?.some(user))
                            }
                        }
                        #if os(iOS)
                        .pickerStyle(.menu)
                        #endif
                    }
                    Section(L("users.password.section", lang)) {
                        SecureField(L("users.password.section", lang), text: $password)
                            .focused($passwordFocused)
                            .onSubmit { attemptLogin() }
                    }
                    if let error {
                        Section {
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(.red)
                        }
                    }
                    Section {
                        Button {
                            attemptLogin()
                        } label: {
                            Text(L("auth.login.button", lang))
                                .frame(maxWidth: .infinity)
                                .fontWeight(.semibold)
                        }
                        .disabled(!canLogin)
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: 480, maxHeight: 420)
            }
            Spacer()
        }
        .navigationTitle(L("auth.login.title", lang))
        .onChange(of: selectedUser) { _, _ in
            password = ""
            error = nil
            passwordFocused = true
        }
    }

    private var canLogin: Bool {
        selectedUser != nil && !password.isEmpty
    }

    private func attemptLogin() {
        guard let user = selectedUser else { return }
        if session.login(user: user, password: password) {
            error = nil
            password = ""
        } else {
            error = L("password.wrong", lang)
        }
    }
}
