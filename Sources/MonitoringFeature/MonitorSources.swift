import Foundation
import Darwin

private struct WeatherSourceError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

public enum HostCPU {
    public static func read() -> CPUReading? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUReading(idle: info.cpu_ticks.2, user: info.cpu_ticks.0, system: info.cpu_ticks.1, nice: info.cpu_ticks.3)
    }
}

public struct WeatherForecast {
    public let current: TemperaturePoint, hourly: [TemperaturePoint]
    public static func decode(_ data: Data) throws -> Self {
        struct Wire: Decodable {
            struct Current: Decodable { let time: Double; let temperature_2m: Double }
            struct Hourly: Decodable { let time: [Double]; let temperature_2m: [Double?] }
            let current: Current; let hourly: Hourly
        }
        let w = try JSONDecoder().decode(Wire.self, from: data)
        guard w.hourly.time.count == w.hourly.temperature_2m.count, abs(w.current.temperature_2m) <= 100 else { throw WeatherSourceError("天气返回数据不完整") }
        return Self(current: TemperaturePoint(Date(timeIntervalSince1970: w.current.time), w.current.temperature_2m), hourly: zip(w.hourly.time, w.hourly.temperature_2m).compactMap { time, value in
            guard let value, abs(value) <= 100 else { return nil }
            return TemperaturePoint(Date(timeIntervalSince1970: time), value)
        })
    }
    public static func load(_ location: WeatherLocation) async throws -> Self {
        var parts = URLComponents(); parts.scheme = "https"; parts.host = "api.open-meteo.com"; parts.path = "/v1/forecast"
        parts.queryItems = ["latitude": String(location.latitude), "longitude": String(location.longitude), "current": "temperature_2m", "hourly": "temperature_2m", "timeformat": "unixtime", "temperature_unit": "celsius", "forecast_hours": "5"].map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw WeatherSourceError("天气坐标无效") }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 20
        let client = URLSession(configuration: config); defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw WeatherSourceError("天气数据暂不可用") }
        return try decode(data)
    }
}
