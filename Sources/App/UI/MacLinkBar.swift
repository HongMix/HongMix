import SwiftUI

/// The strip at the top of a tool window: which Mac it operates. Nothing at all until this Mac has a main Mac.
struct MacLinkBar: View {
    @ObservedObject private var link = MacLink.shared
    @ObservedObject private var sub = MacMedia.shared.sub
    let tool: MacTool
    let title: String
    var body: some View {
        if link.hasMain {
            let on = link.isRemote(tool), why = on ? link.trouble(tool) : nil
            VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 12, weight: .bold))
                // which Mac: said by the choice at the right; here only what is wrong
                if on, !link.connected, let why { Text(why).font(.system(size: 11)).foregroundColor(.orange).lineLimit(1).help(why) }
                if on, let n = link.notes[tool] { Text(n).font(.system(size: 11)).foregroundColor(.orange).lineLimit(1).help(n) }
                Spacer(minLength: 8)
                Picker("", selection: Binding(get: { link.isRemote(tool) }, set: { v in sub.choose(tool, v) })) {
                    Text(L("이 맥")).tag(false)
                    Text(link.mainName.isEmpty ? L("메인 맥") : link.mainName).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().id(sub.refused)
            }
            .padding(.horizontal, 12).frame(height: 34)
            // connected, but this tool is not to be operated: too long for the strip
            if link.connected, let why {
                Text(why).font(.system(size: 11)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.bottom, 7)
            }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? (why == nil ? Color(red: 0.08, green: 0.24, blue: 0.14) : Color(red: 0.32, green: 0.2, blue: 0.05)) : Theme.window)
        }
    }
}
