import Foundation

/// Sube la voz para el altavoz pequeño del reloj sin recortarla.
/// 1) Quita los graves que ese altavoz no reproduce y que gastan margen.
/// 2) Compresor: la voz baja sube hasta `maxGain`; en los picos la ganancia baja sola.
/// 3) Un tope suave garantiza que ninguna muestra pase de 1.
/// Uso en serie; no guarda audio, solo el estado del filtro y la envolvente.
public struct PlaybackLeveler: Sendable {
    public let maxGain: Float
    public let ceiling: Float
    private let attack: Float, release: Float
    private let b0: Float, b1: Float, b2: Float, a1: Float, a2: Float
    private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
    private var envelope: Float = 0

    public init(maxGain: Float = 6, ceiling: Float = 0.9, sampleRate: Double = 48_000, highPass: Double = 220) {
        self.maxGain = max(1, maxGain)
        self.ceiling = min(0.98, max(0.1, ceiling))
        attack = Float(exp(-1 / (0.001 * sampleRate)))
        release = Float(exp(-1 / (0.080 * sampleRate)))
        // Paso alto de segundo orden (Butterworth).
        let w = 2 * Double.pi * highPass / sampleRate, alpha = sin(w) / (2 * 0.7071), c = cos(w), a0 = 1 + alpha
        b0 = Float((1 + c) / 2 / a0); b1 = Float(-(1 + c) / a0); b2 = Float((1 + c) / 2 / a0)
        a1 = Float(-2 * c / a0); a2 = Float((1 - alpha) / a0)
    }

    public mutating func process(_ sample: Float) -> Float {
        let filtered = b0 * sample + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = sample; y2 = y1; y1 = filtered
        let level = abs(filtered)
        envelope = level > envelope ? attack * envelope + (1 - attack) * level : release * envelope + (1 - release) * level
        let value = filtered * min(maxGain, ceiling / max(envelope, 1e-4))
        let size = abs(value)
        guard size > ceiling else { return value }
        // Los picos que el compresor aún no ha alcanzado se redondean, no se cortan.
        let rounded = ceiling + (1 - ceiling) * tanh((size - ceiling) / (1 - ceiling))
        return value < 0 ? -rounded : rounded
    }

    public mutating func reset() { x1 = 0; x2 = 0; y1 = 0; y2 = 0; envelope = 0 }
}
