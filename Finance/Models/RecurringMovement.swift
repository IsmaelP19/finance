//
//  RecurringMovement.swift
//  Finance
//
//  Created by OpenCode on 17/02/2026.
//

import Foundation
import SwiftData

enum RecurringMovementFrequency: String, CaseIterable, Codable, Identifiable {
    case weekly = "weekly"
    case monthly = "monthly"
    case bimonthly = "bimonthly"
    case quarterly = "quarterly"
    case semiannual = "semiannual"
    case yearly = "yearly"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .weekly:
            return "Semanal"
        case .monthly:
            return "Mensual"
        case .bimonthly:
            return "Bimestral"
        case .quarterly:
            return "Trimestral"
        case .semiannual:
            return "Semestral"
        case .yearly:
            return "Anual"
        }
    }

    /// Meses entre dos fechas. `nil` si la frecuencia se cuenta en días.
    var monthInterval: Int? {
        switch self {
        case .weekly: return nil
        case .monthly: return 1
        case .bimonthly: return 2
        case .quarterly: return 3
        case .semiannual: return 6
        case .yearly: return 12
        }
    }
}

/// Plantilla de movimiento recurrente.
/// No impacta el saldo hasta que se confirma cada ocurrencia, a mano o al abrir la app.
@Model
final class RecurringMovement {
    var id: UUID
    var concept: String
    var amount: Decimal
    var typeRaw: String
    var frequencyRaw: String
    var dayOfMonth: Int
    var startDate: Date
    var endDate: Date?
    var notes: String
    var isActive: Bool
    var skippedOccurrenceDatesData: Data = Data()
    /// Deuda cuya cuota representa esta regla.
    var debtId: UUID?
    /// Si tiene valor, las ocurrencias desde ese día se anotan solas al abrir la
    /// app. Sin valor, hay que confirmarlas.
    var autoRegisterFrom: Date?
    /// El usuario lo cuenta como suscripción. Solo tiene sentido en gastos.
    var isSubscription: Bool = false
    var createdAt: Date
    var updatedAt: Date

    var account: BankAccount?
    /// Cuenta que recibe el dinero en las transferencias.
    var destinationAccount: BankAccount?
    var category: MovementCategory?

    var type: MovementType {
        get { MovementType(rawValue: typeRaw) ?? .expense }
        set { typeRaw = newValue.rawValue }
    }

    var registersAutomatically: Bool {
        autoRegisterFrom != nil
    }

    /// La última cuota de una deuda puede tener otro importe: siempre se confirma a mano.
    func registersAutomatically(on dueDate: Date, calendar: Calendar) -> Bool {
        guard registersAutomatically else { return false }
        guard debtId != nil, isActive, let endDate else { return true }
        return calendar.compare(dueDate, to: endDate, toGranularity: .month) == .orderedAscending
    }

    /// Acción para cambiar entre registro automático y confirmación manual.
    var automaticToggleTitle: String {
        switch (type == .transfer, registersAutomatically) {
        case (true, true): return "Confirmarla a mano"
        case (true, false): return "Anotarla automáticamente"
        case (false, true): return "Confirmarlo a mano"
        case (false, false): return "Anotarlo automáticamente"
        }
    }

    /// Una transferencia necesita sus dos cuentas activas para poder registrarse.
    var hasActiveAccounts: Bool {
        guard account?.isActive == true else { return false }
        return type != .transfer || destinationAccount?.isActive == true
    }

    /// Cuenta, o «origen → destino» en las transferencias.
    var accountsText: String {
        let source = account?.name ?? "Cuenta no disponible"
        guard type == .transfer else { return source }
        return "\(source) → \(destinationAccount?.name ?? "Cuenta no disponible")"
    }

    var frequency: RecurringMovementFrequency {
        get { RecurringMovementFrequency(rawValue: frequencyRaw) ?? .monthly }
        set { frequencyRaw = newValue.rawValue }
    }

    var skippedOccurrenceDates: [Date] {
        get {
            guard !skippedOccurrenceDatesData.isEmpty else { return [] }
            return (try? JSONDecoder().decode([Date].self, from: skippedOccurrenceDatesData)) ?? []
        }
        set {
            skippedOccurrenceDatesData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    init(
        concept: String,
        amount: Decimal,
        type: MovementType,
        frequency: RecurringMovementFrequency = .monthly,
        dayOfMonth: Int,
        startDate: Date,
        endDate: Date? = nil,
        account: BankAccount? = nil,
        destinationAccount: BankAccount? = nil,
        category: MovementCategory? = nil,
        notes: String = "",
        isActive: Bool = true,
        skippedOccurrenceDates: [Date] = [],
        autoRegisterFrom: Date? = nil,
        isSubscription: Bool = false
    ) {
        self.id = UUID()
        self.concept = concept
        self.amount = amount
        self.typeRaw = type.rawValue
        self.frequencyRaw = frequency.rawValue
        self.dayOfMonth = min(max(dayOfMonth, 1), 31)
        self.startDate = startDate
        self.endDate = endDate
        self.account = account
        self.destinationAccount = destinationAccount
        self.autoRegisterFrom = autoRegisterFrom
        self.isSubscription = isSubscription
        self.category = category
        self.notes = notes
        self.isActive = isActive
        self.skippedOccurrenceDatesData = (try? JSONEncoder().encode(skippedOccurrenceDates)) ?? Data()
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: - Codable DTO para Export/Import JSON

nonisolated struct RecurringMovementDTO: Codable, Sendable {
    let id: UUID
    let concept: String
    let amount: Decimal
    let type: String
    let frequency: String
    let dayOfMonth: Int
    let startDate: Date
    let endDate: Date?
    let notes: String
    let isActive: Bool
    let skippedOccurrenceDates: [Date]
    let createdAt: Date
    let updatedAt: Date
    let accountId: UUID?
    let categoryId: UUID?
    let debtId: UUID?
    let destinationAccountId: UUID?
    let autoRegisterFrom: Date?
    let isSubscription: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case concept
        case amount
        case type
        case frequency
        case dayOfMonth
        case startDate
        case endDate
        case notes
        case isActive
        case skippedOccurrenceDates
        case createdAt
        case updatedAt
        case accountId
        case categoryId
        case debtId
        case destinationAccountId
        case autoRegisterFrom
        case isSubscription
    }

    init(from recurring: RecurringMovement) {
        id = recurring.id
        concept = recurring.concept
        amount = recurring.amount
        type = recurring.typeRaw
        frequency = recurring.frequencyRaw
        dayOfMonth = recurring.dayOfMonth
        startDate = recurring.startDate
        endDate = recurring.endDate
        notes = recurring.notes
        isActive = recurring.isActive
        skippedOccurrenceDates = recurring.skippedOccurrenceDates
        createdAt = recurring.createdAt
        updatedAt = recurring.updatedAt
        accountId = recurring.account?.id
        categoryId = recurring.category?.id
        debtId = recurring.debtId
        destinationAccountId = recurring.destinationAccount?.id
        autoRegisterFrom = recurring.autoRegisterFrom
        isSubscription = recurring.isSubscription
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        concept = try container.decode(String.self, forKey: .concept)
        amount = try container.decode(Decimal.self, forKey: .amount)
        type = try container.decode(String.self, forKey: .type)
        frequency = try container.decodeIfPresent(String.self, forKey: .frequency) ?? RecurringMovementFrequency.monthly.rawValue
        dayOfMonth = try container.decode(Int.self, forKey: .dayOfMonth)
        startDate = try container.decode(Date.self, forKey: .startDate)
        endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        skippedOccurrenceDates = try container.decodeIfPresent([Date].self, forKey: .skippedOccurrenceDates) ?? []
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        accountId = try container.decodeIfPresent(UUID.self, forKey: .accountId)
        categoryId = try container.decodeIfPresent(UUID.self, forKey: .categoryId)
        debtId = try container.decodeIfPresent(UUID.self, forKey: .debtId)
        destinationAccountId = try container.decodeIfPresent(UUID.self, forKey: .destinationAccountId)
        autoRegisterFrom = try container.decodeIfPresent(Date.self, forKey: .autoRegisterFrom)
        isSubscription = try container.decodeIfPresent(Bool.self, forKey: .isSubscription) ?? false
    }

    func toModel() -> RecurringMovement {
        // Las copias antiguas no guardaban destino: sin él no puede ser una transferencia.
        let decodedType = MovementType(rawValue: type) ?? .expense
        let recurring = RecurringMovement(
            concept: concept,
            amount: amount,
            type: decodedType == .transfer && destinationAccountId == nil ? .expense : decodedType,
            frequency: RecurringMovementFrequency(rawValue: frequency) ?? .monthly,
            dayOfMonth: dayOfMonth,
            startDate: startDate,
            endDate: endDate,
            account: nil,
            category: nil,
            notes: notes,
            isActive: isActive,
            skippedOccurrenceDates: skippedOccurrenceDates,
            autoRegisterFrom: autoRegisterFrom,
            isSubscription: isSubscription
        )

        recurring.id = id
        recurring.debtId = debtId
        recurring.createdAt = createdAt
        recurring.updatedAt = updatedAt
        return recurring
    }
}
