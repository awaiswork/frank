import SwiftUI

// Temporary stand-ins while each screen is rebuilt. Deleted once all exist.
struct BudgetsView: View { let user: UserOut; var body: some View { Text("Budgets") } }
struct AdvisorView: View { let user: UserOut; var body: some View { Text("Ask") } }
struct WealthView: View { let user: UserOut; var body: some View { Text("Wealth") } }
struct LendingView: View { let user: UserOut; var body: some View { Text("Lending") } }
struct RecurringView: View { let user: UserOut; var body: some View { Text("Repeating") } }
struct GoalsView: View { let user: UserOut; var body: some View { Text("Goals") } }
struct InsightView: View { let user: UserOut; var body: some View { Text("Insight") } }
struct SettingsView: View { let user: UserOut; var body: some View { Text("Settings") } }
struct SentenceCapture: View { let user: UserOut; var body: some View { Text("Capture") } }
enum Onboarding {
    static func isNeeded(for user: UserOut) -> Bool { false }
}
struct OnboardingView: View { let user: UserOut; let done: () -> Void; var body: some View { Text("Onboarding") } }
