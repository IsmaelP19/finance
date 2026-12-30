//
//  FinanceApp.swift
//  Finance
//
//  Created by Ismael Pérez on 11/02/2026.
//

import SwiftUI
import UserNotifications
import SwiftData
import BackgroundTasks
import Foundation
import os
#if canImport(UIKit)
import UIKit
#endif

private actor ModelContainerProvider {
    static let shared = ModelContainerProvider()

    private var cachedContainer: ModelContainer?
    private var loadingTask: Task<ModelContainer, Error>?

    func loadIfNeeded() async throws -> ModelContainer {
        if let cachedContainer {
            return cachedContainer
        }

        if let loadingTask {
            return try await loadingTask.value
        }

        let task = Task {
            try await Self.buildContainerOnBackgroundQueue()
        }
        loadingTask = task

        do {
            let container = try await task.value
            cachedContainer = container
            loadingTask = nil
            return container
        } catch {
            loadingTask = nil
            throw error
        }
    }

    private nonisolated static func buildContainerOnBackgroundQueue() async throws -> ModelContainer {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try makeContainer())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated static func makeContainer() throws -> ModelContainer {
        DataIntegrityRepairService.repairBeforeOpeningModelContainer()

        let schema = Schema([
            Bank.self,
            BankAccount.self,
            MovementCategory.self,
            Movement.self,
            InvestmentSnapshot.self,
            RecurringMovement.self,
            Budget.self,
            BudgetItem.self,
            Debt.self,
        ])
        let modelConfiguration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false
        )

        return try ModelContainer(
            for: schema,
            configurations: [modelConfiguration]
        )
    }
}

@main
struct FinanceApp: App {
    @Environment(\.scenePhase) private var scenePhase

    private let logger = Logger(subsystem: "Finance", category: "AppLaunch")

    @State private var sharedModelContainer: ModelContainer?
    @State private var modelContainerError: String?
    @State private var deepLinkRouter = DeepLinkRouter.shared
    @AppStorage(AppLaunchUX.hasAccountsSnapshotKey) private var hasAccountsSnapshot = false

    var body: some Scene {
        WindowGroup {
            Group {
                if let modelContainerError {
                    ContentUnavailableView(
                        "No se pudo iniciar la base de datos",
                        systemImage: "externaldrive.badge.exclamationmark",
                        description: Text(modelContainerError)
                    )
                } else {
                    ZStack {
                        FinanceLaunchPlaceholderView()
                            .opacity(sharedModelContainer == nil ? 1 : 0)

                        if hasAccountsSnapshot {
                            FinanceHomeSkeletonView()
                                .opacity(sharedModelContainer == nil ? 1 : 0)
                        }

                        if let sharedModelContainer {
                            ContentView()
                                .modelContainer(sharedModelContainer)
                                .environment(deepLinkRouter)
                                .opacity(1)
                        }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.38), value: sharedModelContainer != nil)
            .task {
                await ensureModelContainerLoaded()
            }
            .onOpenURL { url in
                deepLinkRouter.handle(url: url)
            }
            .onChange(of: scenePhase) { _, newPhase in
                handleScenePhaseChange(newPhase)
            }
        }
        .backgroundTask(.appRefresh(AutoBackupService.taskIdentifier)) {
            do {
                let container = try await ModelContainerProvider.shared.loadIfNeeded()
                await AutoBackupService.handleBackgroundRefresh(modelContainer: container)
            } catch {
                return
            }
        }
    }

    init() {
        CrashReportService.shared.install()
        UNUserNotificationCenter.current().delegate = RecurringPaymentNotificationDelegate.shared
        AutoBackupService.refreshBackgroundScheduleFromSettings()
        configureNavigationBarTypography()
    }

    private func configureNavigationBarTypography() {
#if canImport(UIKit)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.largeTitleTextAttributes[.font] = FinanceGlassTokens.Typography.navigationLargeTitleUIFont()
        appearance.largeTitleTextAttributes[.kern] = FinanceGlassTokens.Typography.cardTitleTracking
        appearance.titleTextAttributes[.font] = FinanceGlassTokens.Typography.navigationInlineTitleUIFont()

        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactScrollEdgeAppearance = appearance
#endif
    }

    private func ensureModelContainerLoaded() async {
        guard sharedModelContainer == nil else { return }

        let start = Date()
        let minimumSkeletonVisibleTime: TimeInterval = 0.12

        do {
            let container = try await ModelContainerProvider.shared.loadIfNeeded()
            try await MainActor.run {
                let repairContext = ModelContext(container)
                try MovementIntegrityRepairService.repairDanglingReimbursements(in: repairContext)
            }
            let duration = Date().timeIntervalSince(start)
            logger.log("Model container loaded in \(duration, format: .fixed(precision: 3)) seconds")

            let remainingSkeletonTime = minimumSkeletonVisibleTime - duration
            if remainingSkeletonTime > 0 {
                try? await Task.sleep(for: .seconds(remainingSkeletonTime))
            }

            await MainActor.run {
                self.sharedModelContainer = container
                self.modelContainerError = nil
            }
        } catch {
            let duration = Date().timeIntervalSince(start)
            logger.error("Model container failed after \(duration, format: .fixed(precision: 3)) seconds: \(error.localizedDescription, privacy: .public)")

            await MainActor.run {
                self.modelContainerError = error.localizedDescription
            }
        }
    }

    private func handleScenePhaseChange(_ newPhase: ScenePhase) {
        switch newPhase {
        case .active:
            CrashReportService.shared.markSessionRunning()
        case .background:
            CrashReportService.shared.markSessionClean()
        case .inactive:
            break
        @unknown default:
            break
        }
    }
}

private struct FinanceLaunchPlaceholderView: View {
    var body: some View {
        FinanceGlassBackground()
            .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct FinanceHomeSkeletonView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    skeletonCard(rows: 3, height: 40)
                    skeletonCard(rows: 2)
                    skeletonBlock(rows: 3)
                    skeletonBlock(rows: 3)
                    skeletonBlock(rows: 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .shimmerSkeleton()
            }
            .financeGlassPageBackground()
            .navigationTitle("Finance")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Image(systemName: "eye")
                        .financeToolbarIconStyle()
                        .foregroundStyle(.secondary)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Image(systemName: "calendar.badge.clock")
                        .financeToolbarIconStyle()
                        .foregroundStyle(.secondary)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Image(systemName: "chart.bar.xaxis")
                        .financeToolbarIconStyle()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Mismas proporciones que Inicio: tarjeta de patrimonio, avisos y bloques con título.
    private func skeletonCard(rows: Int, height: CGFloat = 16) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            bar(width: 190, height: height)
            ForEach(1..<rows, id: \.self) { _ in
                HStack {
                    bar(width: 120)
                    Spacer()
                    bar(width: 80)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .financeGlassCard()
    }

    private func skeletonBlock(rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            bar(width: 140, height: 20)
            skeletonCard(rows: rows)
        }
    }

    private func bar(width: CGFloat, height: CGFloat = 16) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(0.14))
            .frame(width: width, height: height)
    }
}

private struct FinanceShimmerModifier: ViewModifier {
    @State private var isAnimating = false

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.0),
                            Color.white.opacity(0.35),
                            Color.white.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: max(80, size.width * 0.45), height: size.height * 1.7)
                    .rotationEffect(.degrees(15))
                    .offset(x: isAnimating ? size.width * 1.35 : -size.width * 0.65)
                    .animation(
                        .linear(duration: 1.15)
                            .repeatForever(autoreverses: false),
                        value: isAnimating
                    )
                }
                .clipped()
            }
            .onAppear {
                isAnimating = true
            }
    }
}

private extension View {
    func shimmerSkeleton() -> some View {
        modifier(FinanceShimmerModifier())
    }
}
