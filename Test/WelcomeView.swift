//
//  WelcomeView.swift
//
//  The first screen for someone who isn't signed in: what the app is, one button to start the
//  14-day free trial, and a small "Log in" link. Sign-up opens in a sheet (business, login,
//  then the plan screen where Apple's sheet appears); "Log in" shows the sign-in form.
//

import SwiftUI

struct WelcomeView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @State private var showingCreateAccount = false
    @State private var showingLogin = false

    var body: some View {
        if showingLogin {
            LoginView(onBack: { showingLogin = false })
        } else {
            welcome
        }
    }

    private func welcomeContent(geo: GeometryProxy, shrinkPicture: Bool) -> some View {
        let heroMax = min(geo.size.height * 0.45, geo.size.width * 600 / 786)
        return VStack(spacing: 0) {
            BrandHeader()
                .padding(.bottom, 24)

            // As tall as the image needs, never more than 45% of the screen. A fixed height
            // keeps it close to the name and headline instead of floating between them.
            Image("WelcomeHero")
                .resizable()
                .scaledToFit()
                .frame(
                    minHeight: shrinkPicture ? 110 : nil,
                    idealHeight: shrinkPicture ? 110 : heroMax,
                    maxHeight: heroMax
                )
                .frame(maxWidth: .infinity)
                .padding(.bottom, 20)
                .accessibilityLabel("Get Bookking messages, home and website screens")

            VStack(spacing: 10) {
                Text("Built for the way you work.")
                    .font(AppDesign.screenHeaderFont(size: 28))
                    .tracking(AppDesign.screenHeaderTracking(forSize: 28))
                    .foregroundStyle(AppDesign.textPrimary)
                    .multilineTextAlignment(.center)
                Text("Messages, bookings, payments and your website, all in one place.")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .readableWidth()

            Spacer(minLength: 20)

            VStack(spacing: 14) {
                Button {
                    MetaTracking.logSignupStep("signup_tapped_get_started")
                    showingCreateAccount = true
                } label: {
                    VStack(spacing: 2) {
                        Text("Get started")
                            .font(.body.weight(.semibold))
                        Text("14-day free trial")
                            .font(.caption)
                            .opacity(0.85)
                    }
                    .foregroundStyle(AppDesign.brandCream)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(AppDesign.brandDark)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    Text("Already have an account?")
                        .foregroundStyle(AppDesign.textSecondary)
                    Button("Log in") { showingLogin = true }
                        .fontWeight(.semibold)
                        .tint(AppDesign.brandWarm)
                }
                .font(.subheadline)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .readableWidth(480)
        }
    }

    private var welcome: some View {
        GeometryReader { geo in
            // Prefer one page with no scrolling: the picture shrinks to the room that is left.
            // If even a small picture cannot fit (small phone, large text), fall back to scrolling.
            ViewThatFits(in: .vertical) {
                welcomeContent(geo: geo, shrinkPicture: true)
                ScrollView {
                    welcomeContent(geo: geo, shrinkPicture: false)
                        .frame(minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .appScreenBackground()
        .onAppear { MetaTracking.logSignupStep("signup_viewed_welcome") }
        .sheet(isPresented: $showingCreateAccount) {
            CreateAccountView()
                .environmentObject(authViewModel)
        }
    }
}

/// Crown and name, pinned at the same height on the welcome and log-in screens so they don't move
/// when one replaces the other.
struct BrandHeader: View {
    var body: some View {
        VStack(spacing: 0) {
            Image("WelcomeCrown")
                .resizable()
                .scaledToFit()
                .frame(height: 84)
                .accessibilityHidden(true)

            Text("Get Bookking")
                .font(AppDesign.brandWordmarkFont(size: 26))
                .tracking(AppDesign.brandWordmarkTracking(forSize: 26))
                .textCase(.uppercase)
                .foregroundStyle(AppDesign.textPrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 36)
    }
}

#Preview {
    WelcomeView()
        .environmentObject(AuthViewModel())
}
