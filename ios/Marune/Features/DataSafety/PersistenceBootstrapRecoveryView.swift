import SwiftUI

struct PersistenceBootstrapRecoveryView: View {
    let report: BootstrapIntegrityReport

    var body: some View {
        ContentUnavailableView {
            Label("데이터 복구가 필요해요", systemImage: "lifepreserver")
        } description: {
            Text("저장된 데이터를 확인하지 못해서 지금은 데이터를 바꿀 수 없어요.")
        } actions: {
            Text("앱을 다시 실행해도 같은 화면이 보이면 백업을 지우지 말고 문의해 주세요.")
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
#if DEBUG
            Text(report.issues.map(\.code).joined(separator: ", "))
                .font(.caption.monospaced())
                .textSelection(.enabled)
#endif
        }
        .padding()
        .accessibilityIdentifier("bootstrap-recovery.screen")
    }
}
