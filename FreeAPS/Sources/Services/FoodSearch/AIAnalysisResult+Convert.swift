import Foundation

/// Food which Claude has recognised in a chat and the user has copied. It is the same answer as from the API, so it is read
/// in the same way. Nothing is guessed here: with a missing or impossible number nothing is imported at all.
struct ClaudeFoodImport: AnalysisServiceBase {
    enum Failure: Error {
        case noFood
        case incomplete
    }

    func read(_ text: String?) throws -> FoodItemGroup {
        // Anything else which was copied is not looked at and not written into the log
        guard let text, text.contains("\"food_items\"") else { throw Failure.noFood }
        guard let result = try? decode(text, as: AIAnalysisResult.self) else { throw Failure.incomplete }
        guard !result.foodItems.isEmpty, result.foodItems.allSatisfy(isComplete) else { throw Failure.incomplete }
        return AIAnalysisResult.createFoodItemGroup(result: result, source: .aiPhoto)
    }

    private func isComplete(_ item: AnalysiedFoodItem) -> Bool {
        guard let portion = item.portionEstimateSize, portion > 0, portion <= 3000, let carbs = item.carbsPer100 else {
            return false
        }
        let macros = [carbs, item.fatPer100 ?? 0, item.proteinPer100 ?? 0]
        return macros.allSatisfy { $0 >= 0 && $0 <= 100 } && macros.reduce(0, +) <= 105
    }
}

extension AIAnalysisResult {
    static func createFoodItemGroup(
        result: AIAnalysisResult,
        source: FoodItemSource
    ) -> FoodItemGroup {
        let items: [FoodItemDetailed] = result.foodItems.map { item in
            let confidence: ConfidenceLevel? = switch item.confidence {
            case .high: .high
            case .medium: .medium
            case .low: .low
            case nil: nil
            }

            var nutritionValues: NutritionValues = [:]
            if let carbs = item.carbsPer100 { nutritionValues[.carbs] = carbs }
            if let fat = item.fatPer100 { nutritionValues[.fat] = fat }
            if let protein = item.proteinPer100 { nutritionValues[.protein] = protein }
            if let fiber = item.fiberPer100 { nutritionValues[.fiber] = fiber }
            if let sugars = item.sugarsPer100 { nutritionValues[.sugars] = sugars }

            let micros: [MicronutrientValue] = item.micronutrient.map {
                MicronutrientValue(
                    substance: $0.substance,
                    amount: $0.amount,
                    amountPer100: $0.amountPer100
                )
            }

            return FoodItemDetailed(
                name: item.name,
                nutrition: .per100(
                    values: nutritionValues,
                    portionSize: item.portionEstimateSize ?? 100
                ),
                micronutrient: micros,
                confidence: confidence,
                brand: item.brand,
                standardServing: item.standardServing,
                standardServingSize: item.standardServingSize,
                units: item.units,
                preparationMethod: item.preparationMethod,
                visualCues: item.visualCues,
                glycemicIndex: item.glycemicIndex,
                assessmentNotes: item.assessmentNotes,
                imageURL: nil,
                standardName: item.standardName,
                source: source
            )
        }

        return FoodItemGroup(
            foodItems: items,
            briefDescription: result.briefDescription,
            overallDescription: result.overallDescription,
            diabetesConsiderations: result.diabetesConsiderations,
            source: source
        )
    }
}
