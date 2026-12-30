#!/usr/bin/env python3
"""Genera una copia de Finance con datos inventados para las capturas de la ficha."""

import argparse
import json
import random
import uuid
from calendar import monthrange
from datetime import date, datetime, time, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

ZONE = ZoneInfo("Europe/Madrid")
MONTHS = 7


def new_id(name: str) -> str:
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"finance-demo/{name}")).upper()


def stamp(day: date, hour: int = 0, minute: int = 0) -> str:
    local = datetime.combine(day, time(hour, minute), ZONE)
    return local.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def month_start(day: date, offset: int) -> date:
    index = day.year * 12 + day.month - 1 + offset
    return date(index // 12, index % 12 + 1, 1)


def on_day(month: date, day: int) -> date:
    return month.replace(day=min(day, monthrange(month.year, month.month)[1]))


def loan_principal(installment: float, monthly_rate: float, count: int) -> float:
    return round(installment * (1 - (1 + monthly_rate) ** -count) / monthly_rate, 2)


def build(today: date) -> dict:
    rng = random.Random(42)
    first_month = month_start(today, 1 - MONTHS)
    created = stamp(month_start(today, -14))
    now = stamp(today, 9)

    banks = [
        {"id": new_id(name), "name": name, "icon": icon, "color": color, "createdAt": created}
        for name, icon, color in (
            ("Banco Aurora", "building.columns.fill", "darkBlue"),
            ("Capital Horizonte", "chart.line.uptrend.xyaxis", "indigo"),
            ("Cartera", "wallet.bifold.fill", "brown"),
        )
    ]
    categories = [
        {"id": new_id(name), "name": name, "icon": icon, "color": color, "createdAt": created}
        for name, icon, color in (
            ("Casa", "house", "teal"),
            ("Supermercado", "cart", "green"),
            ("Comer fuera", "forkKnife", "orange"),
            ("Transporte", "bus", "blue"),
            ("Ocio", "gameController", "indigo"),
            ("Salud", "heart", "pink"),
            ("Suscripciones", "tv", "brown"),
            ("Compras", "bag", "purple"),
            ("Bicicleta", "bicycle", "coral"),
            ("Nómina", "banknote", "forest"),
        )
    ]
    daily, savings, cash = new_id("Cuenta diaria"), new_id("Ahorro"), new_id("Efectivo")
    fund, debt = new_id("Fondo indexado"), new_id("Bicicleta eléctrica")

    movements: list[dict] = []

    def add(concept, amount, day, hour, category=None, kind="expense", account=daily, **extra):
        if day > today:
            return
        moment = stamp(day, hour, rng.randrange(60))
        movements.append({
            "id": new_id(f"{concept}/{moment}/{len(movements)}"),
            "concept": concept, "amount": round(amount, 2), "type": kind,
            "occurredAt": moment, "notes": "", "accountId": account,
            "categoryId": new_id(category) if category else None,
            "createdAt": moment, "updatedAt": moment, **extra,
        })

    # Recurrentes, ya confirmados en los meses pasados.
    rules = []
    for concept, amount, day, category, kind, extra in (
        ("Alquiler", 720, 1, "Casa", "expense", {}),
        ("Luz y agua", 64.30, 6, "Casa", "expense", {}),
        ("Bicicleta eléctrica", 65.40, 8, "Bicicleta", "expense", {"debtId": debt}),
        ("Música sin anuncios", 10.99, 12, "Suscripciones", "expense", {"isSubscription": True}),
        ("Películas en casa", 8.99, 18, "Suscripciones", "expense", {"isSubscription": True}),
        ("Nómina", 2180, 28, "Nómina", "income", {}),
    ):
        rule = new_id(f"recurrente/{concept}")
        rules.append({
            "id": rule, "concept": concept, "amount": amount, "type": kind,
            "frequency": "monthly", "dayOfMonth": day,
            "startDate": stamp(on_day(first_month, day)), "createdAt": created, "updatedAt": created,
            "accountId": daily, "categoryId": new_id(category), **extra,
        })
        for offset in range(MONTHS):
            due = on_day(month_start(first_month, offset), day)
            add(concept, amount, due, 9, category, kind,
                recurringRuleId=rule, recurringScheduledAt=stamp(due),
                debtId=extra.get("debtId"))

    # Gasto del día a día.
    habits = (
        ("Supermercado", ("Mercado del Barrio", "Frutería Lola", "Súper La Plaza"), 24, 58, 6),
        ("Comer fuera", ("Café La Esquina", "Menú El Patio", "Pizzería Roma"), 4, 27, 7),
        ("Transporte", ("Abono de metro", "Tren de cercanías"), 6, 22, 4),
        ("Ocio", ("Cine Aurora", "Librería Alba", "Rocódromo"), 9, 32, 3),
        ("Salud", ("Farmacia Central",), 7, 24, 1),
        ("Compras", ("Zapatería Luna", "Casa y Hogar"), 22, 61, 1),
    )
    recent = today - timedelta(days=3)
    for offset in range(MONTHS):
        month = month_start(first_month, offset)
        for category, places, low, high, times in habits:
            for _ in range(times):
                day = on_day(month, rng.randint(2, 28))
                if day < recent:
                    # El mes en curso va algo por debajo de lo habitual.
                    factor = 0.8 if offset == MONTHS - 1 else 1
                    add(rng.choice(places), rng.uniform(low, high) * factor, day, rng.randint(10, 21), category)
        add("Traspaso a ahorro", 300, on_day(month, 28), 18, kind="transfer", destinationAccountId=savings)

    yesterday = today - timedelta(days=1)
    add("Mercado del Barrio", 31.85, today, 12, "Supermercado")
    add("Café La Esquina", 3.20, today, 9, "Comer fuera")
    add("Cena con amigos", 84, yesterday, 21, "Comer fuera", personalAmount=28)
    add("Farmacia Central", 9.75, yesterday, 11, "Salud")
    add("Cine Aurora", 17.80, today - timedelta(days=2), 19, "Ocio")
    add("Tren de cercanías", 8.40, today - timedelta(days=2), 8, "Transporte")

    balances = {daily: 1650.0, savings: 6400.0, cash: 85.0}
    movements.sort(key=lambda item: item["occurredAt"])
    for item in movements:
        sign = 1 if item["type"] == "income" else -1
        balances[item["accountId"]] = round(balances[item["accountId"]] + sign * item["amount"], 2)
        if target := item.get("destinationAccountId"):
            balances[target] = round(balances[target] + item["amount"], 2)
        item["resultingBalance"] = balances[item["accountId"]]

    # Fondo: aportación de 150 € al mes y valor de mercado semanal.
    snapshots, units, invested, price = [], 0.0, 0.0, 100.0
    day, last_month = month_start(today, -13), None
    while day <= today:
        if last_month != (day.year, day.month):
            amount = 2400 if last_month is None else 150
            units, invested, last_month = units + amount / price, invested + amount, (day.year, day.month)
        snapshots.append({
            "id": new_id(f"fondo/{day}"), "snapshotDate": stamp(day), "investedAmount": invested,
            "marketValue": round(units * price, 2), "createdAt": stamp(day), "updatedAt": stamp(day),
            "accountId": fund,
        })
        if day == today:
            break
        price *= 1 + rng.gauss(0.0024, 0.011)
        day = min(day + timedelta(days=7), today)
    market = snapshots[-1]["marketValue"]

    def account(identifier, name, bank, kind, balance, **extra):
        return {
            "id": identifier, "name": name, "bankId": new_id(bank), "accountType": kind,
            "balance": balance, "currency": "EUR", "notes": "", "createdAt": created, "updatedAt": now, **extra,
        }

    rate = 5.9
    paid, total = 14, 36
    next_payment = on_day(month_start(today, 1), 8)
    budget = {
        "Supermercado": 280, "Comer fuera": 130, "Transporte": 70,
        "Ocio": 80, "Salud": 40, "Suscripciones": 25, "Compras": 75,
    }
    return {
        "version": 1, "exportDate": now, "banks": banks,
        "accounts": [
            account(daily, "Cuenta diaria", "Banco Aurora", "checking", balances[daily]),
            account(savings, "Ahorro", "Banco Aurora", "savings", balances[savings]),
            account(fund, "Fondo indexado", "Capital Horizonte", "investment", market,
                    investedAmount=invested, marketValue=market, marketValueUpdatedAt=now),
            account(cash, "Efectivo", "Cartera", "cash", balances[cash]),
        ],
        "categories": categories, "movements": movements, "investmentSnapshots": snapshots,
        "recurringMovements": rules,
        "budgets": [{
            "id": new_id("presupuesto"), "totalAmount": sum(budget.values()),
            "createdAt": created, "updatedAt": created,
            "items": [
                {"id": new_id(f"presupuesto/{name}"), "allocatedAmount": amount,
                 "createdAt": created, "categoryId": new_id(name)}
                for name, amount in budget.items()
            ],
        }],
        "debts": [{
            "id": debt, "name": "Bicicleta eléctrica",
            "outstandingPrincipal": loan_principal(65.40, rate / 1200, total - paid),
            "nextPaymentDate": stamp(next_payment),
            "finalPaymentDate": stamp(on_day(month_start(next_payment, total - paid - 1), 8)),
            "annualRate": rate, "installmentAmount": 65.40,
            "initialAmount": loan_principal(65.40, rate / 1200, total), "totalInstallments": total,
            "notes": "", "createdAt": now, "updatedAt": now,
        }],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--date", type=date.fromisoformat, default=date.today())
    args = parser.parse_args()
    args.output.write_text(json.dumps(build(args.date), ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
