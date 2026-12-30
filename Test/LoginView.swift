//
//  LoginView.swift
//
//  Business sign-in; new accounts open the marketing sign-up wizard in an in-app sheet.
//

import SwiftUI
import UIKit
import FirebaseAuth

struct LoginView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @State private var email = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage = ""
    @State private var isPasswordVisible = false
    @State private var showingCreateAccount = false
    /// Set when this form was opened from the welcome screen: shows a Back button.
    var onBack: (() -> Void)?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 32) {
                    BrandHeader()
                    signInCard
                }
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .appScreenBackground()
            // No navigation bar: it would push the crown and name lower than on the welcome screen.
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .topLeading) {
                if let onBack {
                    Button("Back", action: onBack)
                        .font(.body)
                        .tint(AppDesign.brandWarm)
                        .frame(minWidth: 44, minHeight: 44)
                        .padding(.leading, 16)
                        .disabled(isLoading)
                }
            }
            .sheet(isPresented: $showingCreateAccount) {
                CreateAccountView()
                    .environmentObject(authViewModel)
            }
        }
    }

    private var signInCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sign in")
                .font(AppDesign.screenHeaderFont(size: 28))
                .tracking(AppDesign.screenHeaderTracking(forSize: 28))
                .foregroundStyle(AppDesign.textPrimary)

            VStack(alignment: .leading, spacing: 8) {
                Text("Email")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppDesign.textPrimary)
                TextField("you@example.com", text: $email)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .autocorrectionDisabled()
                    .onChange(of: email) { email = email.filter { !$0.isWhitespace } }
                    .padding(12)
                    .background(AppDesign.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(AppDesign.chipBorder, lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Password")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppDesign.textPrimary)
                HStack {
                    if isPasswordVisible {
                        TextField("Password", text: $password)
                            .onChange(of: password) { password = password.filter { !$0.isWhitespace } }
                    } else {
                        SecureField("Password", text: $password)
                            .onChange(of: password) { password = password.filter { !$0.isWhitespace } }
                    }
                    Button(action: { isPasswordVisible.toggle() }) {
                        Image(systemName: isPasswordVisible ? "eye.slash.fill" : "eye.fill")
                            .foregroundStyle(AppDesign.textSecondary)
                    }
                }
                .padding(12)
                .background(AppDesign.searchBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AppDesign.chipBorder, lineWidth: 1)
                )

                HStack {
                    Spacer()
                    Button(action: openMarketingForgotPassword) {
                        Text("Forgot password?")
                            .font(.subheadline)
                    }
                    .foregroundStyle(AppDesign.linkAccent)
                    .disabled(isLoading)
                }
                .padding(.top, 4)
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
            }

            Button(action: performSignIn) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Sign in")
                }
            }
            .buttonStyle(AppPrimaryButtonStyle(enabled: !isLoading && !email.isEmpty && !password.isEmpty))
            .disabled(isLoading || email.isEmpty || password.isEmpty)

            Button {
                showingCreateAccount = true
            } label: {
                Text("Create an account")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(AppDesign.textPrimary)
            .padding(.vertical, 14)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AppDesign.chipBorder, lineWidth: 1)
            )
        }
        .padding(24)
        .appCard()
        .padding(.horizontal, 24)
        .readableWidth(520)
    }

    private func openMarketingForgotPassword() {
        guard let url = Constants.Hosting.marketingForgotPasswordURL(email: email) else { return }
        InAppSafari.openSync(url, context: .general)
    }

    private func performSignIn() {
        isLoading = true
        errorMessage = ""
        Task {
            do {
                try await authViewModel.signIn(email: email, password: password)
            } catch {
                await MainActor.run {
                    errorMessage = Self.signInMessage(for: error)
                    isLoading = false
                }
            }
        }
    }

    /// Plain words for a failed sign-in. A wrong email and a wrong password read the same, so the
    /// form can't be used to find out which emails have accounts.
    private static func signInMessage(for error: Error) -> String {
        switch AuthErrorCode(rawValue: (error as NSError).code) {
        case .invalidCredential, .wrongPassword, .userNotFound, .invalidEmail:
            return "Email or password is incorrect."
        case .tooManyRequests:
            return "Too many tries. Try again later, or reset your password."
        case .networkError:
            return "No connection. Check your internet and try again."
        default:
            return "Couldn’t sign in. Please try again."
        }
    }
}
