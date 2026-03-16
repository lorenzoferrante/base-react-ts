//
//  PookiePartyApp.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import SwiftUI

@main
struct PookiePartyApp: App {
    let defaults = UserDefaults.standard
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    defaults.initDefaults()
                }
        }
    }
    
    
    
}
