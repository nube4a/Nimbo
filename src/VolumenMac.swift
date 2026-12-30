import CoreAudio
import AudioToolbox

// Volumen de salida de la Mac: el mismo de las teclas y del Centro de control
enum VolumenMac {
    private static func direccion(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    // Puede cambiar en cualquier momento (audifonos, parlantes): se pregunta cada vez
    private static func salida() -> AudioDeviceID? {
        var d = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var tam = UInt32(MemoryLayout<AudioDeviceID>.size)
        let r = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &d, 0, nil, &tam, &id)
        return r == noErr && id != 0 ? id : nil
    }

    // De 0 a 100; silenciado cuenta como 0. nil: la salida no deja controlar el volumen
    static func leer() -> Double? {
        guard let id = salida() else { return nil }
        var d = direccion(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var v = Float32(0)
        var tam = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(id, &d, 0, nil, &tam, &v) == noErr else { return nil }
        var m = direccion(kAudioDevicePropertyMute)
        var mudo = UInt32(0)
        var tamMudo = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(id, &m, 0, nil, &tamMudo, &mudo) == noErr && mudo != 0 { return 0 }
        return (Double(v) * 100).rounded()
    }

    static func poner(_ n: Double) {
        guard let id = salida() else { return }
        var d = direccion(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var v = Float32(min(100, max(0, n)) / 100)
        AudioObjectSetPropertyData(id, &d, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        var m = direccion(kAudioDevicePropertyMute)
        var mudo: UInt32 = n <= 0 ? 1 : 0
        AudioObjectSetPropertyData(id, &m, 0, nil, UInt32(MemoryLayout<UInt32>.size), &mudo)
    }
}
