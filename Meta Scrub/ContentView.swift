//
//  ContentView.swift
//  Meta Scrub
//

import SwiftUI

struct ContentView: View {
    @State private var model = AppModel()

    var body: some View {
        NavigationStack {
            Group {
                if model.items.isEmpty {
                    WelcomeView(model: model)
                } else {
                    ItemListView(model: model)
                }
            }
        }
        .onChange(of: model.selection) { _, newValue in
            guard !newValue.isEmpty else { return }
            Task { await model.importSelection() }
        }
        .sensoryFeedback(.success, trigger: model.completionPulse)
    }
}

#Preview {
    ContentView()
}
