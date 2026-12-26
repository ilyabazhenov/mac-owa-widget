import SwiftUI

struct MeetingReminderBannerView: View {
    @AppStorage(PresentationPrivacy.key) private var presenting = false
    let title: String
    let subtitle: String
    let items: [MeetingReminderItem]
    let accentColor: Color
    let joinTitle: String
    let dismissTitle: String
    let onJoin: (MeetingReminderItem) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(PresentationPrivacy(enabled: presenting).title(title, placeholder: "OWA Widget"))
                    .font(.app(.headline, weight: .semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay { PanelDragHandle() }

            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            Text(presenting ? items.first.map(timeRange) ?? "" : subtitle)
                .font(.app(.footnote))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 10)

            meetingRows
                .opacity(presenting ? 0 : 1)
                .disabled(presenting)
                .allowsHitTesting(!presenting)
                .accessibilityHidden(presenting)

            Divider()
                .opacity(0.7)

            HStack(spacing: 8) {
                Button(dismissTitle, action: onDismiss)
                    .buttonStyle(.plain)
                    .font(.app(.body, weight: .medium))
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 340, alignment: .leading)
        .background(bannerBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accentColor.opacity(0.22), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
    }

    private var bannerBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(accentColor.opacity(0.12))
        }
    }

    @ViewBuilder
    private var meetingRows: some View {
        VStack(spacing: 6) {
            ForEach(items, id: \.eventID) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.platform.systemIcon)
                        .font(.app(.caption, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 14)

                    Text(timeRange(item))
                        .font(.app(.footnote, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .leading)

                    Text(item.title)
                        .font(.app(.footnote))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if item.hasJoinURL {
                        Button(joinTitle) {
                            onJoin(item)
                        }
                        .buttonStyle(.plain)
                        .font(.app(.footnote, weight: .semibold))
                        .foregroundStyle(accentColor)
                    } else {
                        Text("-")
                            .font(.app(.footnote, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func timeRange(_ item: MeetingReminderItem) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = AppTimeZone.zone
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return "\(formatter.string(from: item.startDate))–\(formatter.string(from: item.endDate))"
    }
}
