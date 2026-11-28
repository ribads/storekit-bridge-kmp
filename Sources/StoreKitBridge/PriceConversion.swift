import Foundation

func priceMicros(from decimal: Decimal) -> Int64 {
    var source = decimal
    var scaled = Decimal()
    var rounded = Decimal()
    NSDecimalMultiplyByPowerOf10(&scaled, &source, 6, .plain)
    NSDecimalRound(&rounded, &scaled, 0, .plain)
    return NSDecimalNumber(decimal: rounded).int64Value
}
