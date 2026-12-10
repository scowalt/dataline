import CoreLocation
import Observation

@Observable
public final class LocationAccess: NSObject, CLLocationManagerDelegate {
    public enum State: Equatable {
        case notAsked
        case allowed
        case refused
    }

    public private(set) var state: State
    private let manager = CLLocationManager()
    private var onChange: () -> Void = {}

    public override init() {
        state = Self.state(of: manager.authorizationStatus)
        super.init()
        manager.delegate = self
    }

    public func whenChanged(_ action: @escaping () -> Void) {
        onChange = action
    }

    public func ask() {
        manager.requestWhenInUseAuthorization()
    }

    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            let next = Self.state(of: status)
            guard next != state else { return }
            state = next
            onChange()
        }
    }

    nonisolated static func state(of status: CLAuthorizationStatus) -> State {
        switch status {
        case .notDetermined: .notAsked
        case .denied, .restricted: .refused
        default: .allowed
        }
    }
}
