import SwiftUI
import Combine

/// Sustituto de `@State`.
///
/// Por qué: en el SDK de macOS 27 `@State` pasó a ser una macro cuyo plugin
/// (SwiftUIMacros) solo viene con Xcode; con Command Line Tools no compila
/// ("plugin for module 'SwiftUIMacros' not found"). `@StateObject` sigue siendo un
/// property wrapper normal, así que guardamos el valor en un objeto observable:
/// misma semántica (vive lo que vive la vista, redibuja al cambiar).
@propertyWrapper
struct Local<Value>: DynamicProperty {
    final class Box: ObservableObject {
        @Published var value: Value
        init(_ v: Value) { value = v }
    }

    @StateObject private var box: Box

    init(wrappedValue: Value) { _box = StateObject(wrappedValue: Box(wrappedValue)) }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> { $box.value }
}
