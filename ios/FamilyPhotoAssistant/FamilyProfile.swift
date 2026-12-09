import Foundation

struct FamilyProfile: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var notes = ""
    var samples: [Data] = []
}

enum FamilyProfileImport {
    /// Add user-labelled samples without overwriting a profile already on the phone.
    static func merged(current: [FamilyProfile], pending: [FamilyProfile]) throws -> [FamilyProfile] {
        guard Set(pending.map(\.id)).count == pending.count,
              pending.allSatisfy({ UUID(uuidString:$0.id) != nil && !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !$0.samples.isEmpty && $0.samples.allSatisfy({ !$0.isEmpty }) }) else {
            throw NSError(domain:"FamilyProfileImport",code:1,userInfo:[NSLocalizedDescriptionKey:"预备档案的编号、称呼或样片不完整，原档案保持。"])
        }
        let known = Set(current.map(\.id))
        return current + pending.filter { !known.contains($0.id) }
    }

    static func validatedServerProfiles(_ incoming: [FamilyProfile]) throws -> [FamilyProfile] {
        let cleaned = incoming.map { p in
            FamilyProfile(id: p.id.trimmingCharacters(in: .whitespacesAndNewlines),
                          name: p.name.trimmingCharacters(in: .whitespacesAndNewlines),
                          notes: p.notes,
                          samples: p.samples)
        }
        guard Set(cleaned.map(\.id)).count == cleaned.count,
              cleaned.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty && !$0.samples.isEmpty && $0.samples.allSatisfy({ !$0.isEmpty }) }) else {
            throw NSError(domain:"FamilyProfileImport",code:2,userInfo:[NSLocalizedDescriptionKey:"服务器下发的家人档案编号、称呼或样板不完整，原档案保持。"])
        }
        return cleaned
    }
}
