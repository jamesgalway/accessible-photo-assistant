import Foundation

enum GuidancePolicy {
    // Camera aiming follows the subject's image position. This is a rotation
    // of the lens, not moving the subject or translating the phone sideways.
    static func instruction(position: String, issue: String, missingEdges: [String], fallback: String) -> String {
        let actions = ["left":"把手机镜头向左转一点", "right":"把手机镜头向右转一点",
                       "top":"把手机镜头向上抬一点", "bottom":"把手机镜头向下压一点"]
        if issue == "clipped" {
            let edges = Set(missingEdges.filter { actions[$0] != nil })
            if edges.count > 1 { return "主体有几边超出画面。把手机往后移一点，让拍摄范围大一些。" }
            if let edge = edges.first, let action = actions[edge] {
                let names = ["left":"左边", "right":"右边", "top":"上边", "bottom":"下边"]
                return "主体\(names[edge]!)超出画面。\(action)。"
            }
        }
        if issue == "aim", let action = actions[position] {
            let names = ["left":"左边", "right":"右边", "top":"上方", "bottom":"下方"]
            return "主体在画面\(names[position]!)。\(action)。"
        }
        if issue == "not_visible" { return "当前画面还没有看到主体，方向暂时不能确定。把手机镜头缓慢向左扫一小段。" }
        if issue == "dark" { return "画面偏暗。请打开补光灯。" }
        if issue == "hold" { return "这个取景可以，手机保持稳定。" }
        return fallback
    }
}
