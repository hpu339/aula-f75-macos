import Foundation

private struct PermissionRequest: Decodable {
    let hook_event_name: String
    let turn_id: String
}

@main
enum CodexApprovalHook {
    static func main() {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let request = try? JSONDecoder().decode(PermissionRequest.self, from: input),
              request.hook_event_name == "PermissionRequest",
              UUID(uuidString: request.turn_id) != nil else { return }

        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("local.f75music.codex.permissionRequest"),
            object: request.turn_id,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
