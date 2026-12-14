import Foundation

/// App-wide endpoints — edit here (not in the UI).
enum AppConfig {
    /// Web dashboard (tappy-web). Dev default is Vite.
    static let dashboardURL = "http://127.0.0.1:5173"

    /// Backend API (tappy-backend).
    static let apiBaseURL = "http://127.0.0.1:3847"
}
