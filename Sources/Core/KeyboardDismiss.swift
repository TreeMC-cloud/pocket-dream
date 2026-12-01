import SwiftUI
import UIKit

/// 让键盘不再“粘住”：点空白处收起、滚动收起、键盘上方常驻“收起”按钮。
extension View {
    /// 点击视图任意空白区域收起键盘（与按钮点击可同时生效）
    func dismissKeyboardOnTap() -> some View {
        simultaneousGesture(
            TapGesture().onEnded {
                Keyboard.dismiss()
            }
        )
    }

    /// 键盘上方加一条工具条，右侧“收起”按钮
    func keyboardDismissToolbar() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起") {
                    Keyboard.dismiss()
                }
            }
        }
    }
}

enum Keyboard {
    static func dismiss() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil
        )
    }
}
