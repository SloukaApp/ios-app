import Foundation

enum Grammar {
    private static let parts = [
        "NOUN": "назоўнік", "VERB": "дзеяслоў", "ADJ": "прыметнік", "ADV": "прыслоўе",
        "NUM": "лічэбнік", "PRON": "займеннік", "ADP": "прыназоўнік", "PART": "часціца",
        "CCONJ": "злучальны злучнік", "SCONJ": "падпарадкавальны злучнік", "INTJ": "выклічнік",
        "X": "іншае"
    ]

    static func part(_ code: String?) -> String? {
        guard let code = code?.nonblank else { return nil }
        return parts[code.uppercased()] ?? code
    }

    // Reading features are English GrammarDB values. Keep unfamiliar tags visible.
    private static let labels: [String: [String: String]] = [
        "case": ["nominative": "назоўны склон", "nom": "назоўны склон", "genitive": "родны склон",
                 "dative": "давальны склон", "accusative": "вінавальны склон", "instrumental": "творны склон",
                 "locative": "месны склон", "vocative": "клічны склон"],
        "number": ["singular": "адзіночны лік", "plural": "множны лік", "sg": "адзіночны лік", "pl": "множны лік"],
        "gender": ["feminine": "жаночы род", "neuter": "ніякі род", "masculine": "мужчынскі род", "common": "агульны род"],
        "mood": ["imperative": "загадны лад"],
        "person": ["first": "1-я асоба", "second": "2-я асоба", "third": "3-я асоба", "impersonal": "безасабовы"],
        "tense": ["past": "прошлы час", "present": "цяперашні час", "future": "будучы час", "pluperfect": "даўномінулы час"],
        "verb_form": ["infinitive": "інфінітыў", "converb": "дзеепрыслоўе", "participle": "дзеепрыметнік"],
        "voice": ["active": "незалежны стан", "passive": "залежны стан"],
        "aspect": ["perfective": "закончанае трыванне", "imperfective": "незакончанае трыванне"],
        "reflexive": ["yes": "зваротны", "no": "незваротны"],
        "conjugation": ["first": "1-е спражэнне", "second": "2-е спражэнне", "irregular": "рознаспрагальны"],
        "transitivity": ["transitive": "пераходны", "intransitive": "непераходны", "ambitransitive": "пераходны і непераходны"],
        "degree": ["positive": "зыходная ступень", "comparative": "вышэйшая ступень", "superlative": "найвышэйшая ступень"],
        "inflection": ["nominal": "іменнае скланенне", "adjectival": "ад’ектыўнае скланенне", "invariable": "нязменны"],
        "noun_type": ["common": "агульны", "proper": "уласны"],
        "animacy": ["animate": "адушаўлёны", "inanimate": "неадушаўлёны"],
        "personal": ["yes": "асабовы", "no": "неасабовы"],
        "abbreviation": ["none": "", "shortening": "скарачэнне", "abbreviation": "абрэвіятура"],
        "declension": ["indeclinable": "нескланяльны", "first": "1-е скланенне", "second": "2-е скланенне",
                       "third": "3-е скланенне", "irregular": "рознаскланяльны", "adjectival": "ад’ектыўнае скланенне",
                       "mixed": "змешанае скланенне", "plural only": "толькі множны лік"],
        "adjective_type": ["qualitative": "якасны", "relative": "адносны", "possessive": "прыналежны"],
        "numeral_type": ["cardinal": "колькасны", "ordinal": "парадкавы", "collective": "зборны", "fractional": "дробавы"],
        "structure": ["simple": "просты", "compound": "складаны"],
        "pronoun_type": ["personal": "асабовы", "reflexive": "зваротны", "possessive": "прыналежны",
                         "demonstrative": "указальны", "definitive": "азначальны", "negative": "адмоўны",
                         "interrogative-relative": "пытальна-адносны", "indefinite": "няпэўны"],
        "conjunction_type": ["subordinating": "падпарадкавальны", "coordinating": "злучальны", "explanatory": "тлумачальны"],
        "plural_only": ["yes": "толькі множны лік"],
        "substantivized": ["yes": "субстантываваны"],
        "form": ["short": "кароткая форма"],
        "usage": ["adverbial": "прыслоўнае ўжыванне", "predicative": "прэдыкатыўнае ўжыванне", "parenthetical": "пабочнае слова"],
        "derived_from": ["noun": "ад назоўніка", "adjective": "ад прыметніка", "numeral": "ад лічэбніка",
                         "pronoun": "ад займенніка", "converb": "ад дзеепрыслоўя", "verb": "ад дзеяслова",
                         "particle": "ад часціцы", "preposition": "ад прыназоўніка"]
    ]

    static func describe(_ features: [String: String]?, tag: String?) -> String? {
        let features = features ?? [:]
        let inflection = ["verb_form", "mood", "tense", "person", "case", "number", "gender"]
        let order = inflection + features.keys.filter { !inflection.contains($0) }.sorted()
        let values = order.compactMap { key -> String? in
            guard let value = features[key] else { return nil }
            return (labels[key]?[value] ?? "\(key) = \(value)").nonblank
        }
        return values.joined(separator: ", ").nonblank ?? tag?.nonblank
    }
}
