//
//  Helper.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import Foundation
import SwiftUI


#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif


#if os(macOS)
extension Image {
    init(platformImage: PlatformImage) {
        self.init(nsImage: platformImage)
    }
}
#else
extension Image {
    init(platformImage: PlatformImage) {
        self.init(uiImage: platformImage)
    }
}
#endif

class Helper {
    
    static let shared = Helper()
    
    private init() {}
    
    public func customUsername() -> String {
        let tropicalFruits: [String] = [
            "banana",
            "mango",
            "papaya",
            "pineapple",
            "guava",
            "coconut",
            "passionfruit",
            "lychee",
            "dragonfruit",
            "kiwi"
        ]
        let randomFruit = tropicalFruits.randomElement() ?? "banana"
        let randomID = Int.random(in: 100...999)
        return "\(randomFruit)_\(randomID)"
    }
    
}
