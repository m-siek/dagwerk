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
        animation: .default)
    private var users: FetchedResults<AppUser>

    @AppStorage(AuthSettings.passwordRequiredKey) private var passwordRequired = true

    @State private var selectedUser: AppUser?
    @State private var password: String = ""
    @State private var error: String?

    @FocusState private var passwordFocused: Bool

    /// In password mode only users with a PIN can log in; in passwordless mode
    /// every user is selectable.
    private var visibleUsers: [AppUser] {
        passwordRequired ? users.filter { $0.passwordHash != nil } : Array(users)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 24) {
                Image("VollgutLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 90)
                Form {
                    Section(L("auth.login.user", lang)) {
                        Picker(L("auth.login.user", lang),
                               selection: $selectedUser) {
                            Text("—").tag(AppUser?.none)
                            ForEach(visibleUsers) { user in
                                Text(user.displayName ?? "").tag(AppUser?.some(user))
                            }
                        }
                        #if os(iOS)
                        .pickerStyle(.menu)
                        #endif
                    }
                    if passwordRequired {
                        Section(L("users.password.section", lang)) {
                            SecureField(L("users.password.section", lang), text: $password)
                                .focused($passwordFocused)
                                .onSubmit { attemptLogin() }
                        }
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
        guard selectedUser != nil else { return false }
        return passwordRequired ? !password.isEmpty : true
    }

    private func attemptLogin() {
        guard let user = selectedUser else { return }
        guard passwordRequired else {
            session.selectUser(user)
            return
        }
        if session.login(user: user, password: password) {
            error = nil
            password = ""
        } else {
            error = L("password.wrong", lang)
        }
    }
}
