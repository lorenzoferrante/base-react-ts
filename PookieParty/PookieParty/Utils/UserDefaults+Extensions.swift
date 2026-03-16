//
//  UserDefaults+Extensions.swift
//  PookieParty
//
//  Created by Lorenzo Ferrante on 3/16/26.
//

import Foundation

enum UserDefaultsKeys: String {
    case USERNAME = "pookieparty_username"
    case SERVER_URL = "pookieparty_server_url"
}

extension UserDefaults {
    
    // MARK: - Save
    
    func setValue<T>(_ value: T, forKey key: UserDefaultsKeys) {
        set(value, forKey: key.rawValue)
    }
    
    // MARK: - Retrieve
    
    func string(forKey key: UserDefaultsKeys, default defaultValue: String = "") -> String {
        return object(forKey: key.rawValue) as? String ?? defaultValue
    }
    
    func int(forKey key: UserDefaultsKeys, default defaultValue: Int = 0) -> Int {
        return object(forKey: key.rawValue) as? Int ?? defaultValue
    }
    
    func double(forKey key: UserDefaultsKeys, default defaultValue: Double = 0.0) -> Double {
        return object(forKey: key.rawValue) as? Double ?? defaultValue
    }
    
    func bool(forKey key: UserDefaultsKeys, default defaultValue: Bool = false) -> Bool {
        return object(forKey: key.rawValue) as? Bool ?? defaultValue
    }
    
    func dataValue(forKey key: UserDefaultsKeys) -> Data? {
        return object(forKey: key.rawValue) as? Data
    }
    
    func stringArray(forKey key: UserDefaultsKeys, default defaultValue: [String] = []) -> [String] {
        return object(forKey: key.rawValue) as? [String] ?? defaultValue
    }
    
    // MARK: - Remove
    
    func removeValue(forKey key: UserDefaultsKeys) {
        removeObject(forKey: key.rawValue)
    }
    
    // MARK: - Initialize
    
    func initDefaults() {
        if self.string(forKey: .SERVER_URL).isEmpty {
            setValue("https://pookieparty.ngrok.app", forKey: .SERVER_URL)
        }
        
        if self.string(forKey: .USERNAME).isEmpty {
            setValue(Helper.shared.customUsername(), forKey: .USERNAME)
        }
    }
}
