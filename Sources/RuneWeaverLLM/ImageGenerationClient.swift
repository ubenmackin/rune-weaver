// Rune Weaver LLM — OpenAI-compatible image generation client.

import Foundation
import RuneWeaverCore

/// Generates images through an OpenAI-compatible `images/generations` endpoint.
public struct OpenAIImageGenerationClient: ImageGenerating, Sendable {
    /// API root (with or without a `/v1` suffix).
    public let baseURL: String
    /// Resolved bearer token, when the endpoint requires auth.
    public let apiKey: String?
    /// Image model identifier sent on every request.
    public let model: String
    /// Shared HTTP client carrying base URL, key, and model.
    private let client: OpenAICompatibleHTTPClient

    /// Creates an image generation client.
    public init(baseURL: String, apiKey: String? = nil, model: String) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.client = OpenAICompatibleHTTPClient(baseURL: baseURL, apiKey: apiKey, model: model)
    }

    /// Builds the canonical request body.
    /// - Parameters:
    ///   - model: Image model identifier.
    ///   - prompt: Natural-language description of the desired image.
    ///   - size: Requested dimensions (e.g. `1024x1024`).
    /// - Returns: Sorted-keys JSON payload for `images/generations`.
    public static func requestBody(model: String, prompt: String, size: String) throws -> Data {
        let payload: [String: Any] = [
            "model": model,
            "prompt": prompt,
            "n": 1,
            "size": size,
            "response_format": "b64_json"
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    /// Extracts the base64 image bytes from an `images/generations` response.
    /// - Parameter data: Response body.
    /// - Returns: Decoded image bytes.
    /// - Throws: `LLMProviderError.invalidResponse` for malformed, URL-only, or empty payloads.
    public static func parseResponse(_ data: Data) throws -> Data {
        let decoded: OpenAIImagesResponseDTO
        do {
            decoded = try JSONDecoder().decode(OpenAIImagesResponseDTO.self, from: data)
        } catch {
            throw LLMProviderError.invalidResponse(
                "Could not decode image generation response: \(error.localizedDescription)"
            )
        }
        // URL-only payloads fail closed: callers only accept inline base64 bytes.
        guard let encoded = decoded.data?.first?.b64JSON, !encoded.isEmpty,
              let imageBytes = Data(base64Encoded: encoded), !imageBytes.isEmpty
        else {
            throw LLMProviderError.invalidResponse("Image generation response carried no b64_json image data.")
        }
        return imageBytes
    }

    /// Generates one image and returns its raw bytes.
    public func generateImage(prompt: String, size: String) async throws -> Data {
        if Task.isCancelled {
            throw CancellationError()
        }
        let body = try Self.requestBody(model: model, prompt: prompt, size: size)
        guard let request = client.makeRequest(path: "/images/generations", body: body, timeout: 120) else {
            throw LLMProviderError.invalidResponse("Malformed image generation URL: \(baseURL)")
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            throw LLMProviderError.unavailable("Image generation request failed: \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw LLMProviderError.invalidResponse("No HTTP response from \(baseURL)")
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let preview = String(data: data, encoding: .utf8).map { String($0.prefix(500)) } ?? ""
            throw LLMProviderError.invalidResponse("Image generation failed (\(http.statusCode)): \(preview)")
        }
        return try Self.parseResponse(data)
    }
}

/// Response body of an OpenAI-compatible `images/generations` call.
private struct OpenAIImagesResponseDTO: Decodable, Sendable {
    /// Generated images, in request order.
    let data: [Item]?
}

/// One generated image entry, accepting base64 or URL forms.
private struct Item: Decodable, Sendable {
    /// Base64-encoded image bytes.
    let b64JSON: String?

    /// Snake keys match the wire shape.
    private enum CodingKeys: String, CodingKey {
        case b64JSON = "b64_json"
    }
}
