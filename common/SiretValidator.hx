package;

/**
	Validation d'un numéro SIRET (14 chiffres, clé de Luhn).
	Exception : les établissements de La Poste (SIREN 356000000) dont la
	somme des chiffres doit être un multiple de 5.
**/
class SiretValidator {
	static inline var LA_POSTE_SIREN:String = "356000000";

	/**
		Retire les espaces, points et tirets de saisie.
	**/
	public static function normalize(siret:String):String {
		if (siret == null) return null;
		return ~/[\s.\-]/g.replace(siret, "");
	}

	/**
		Vérifie un SIRET déjà normalisé.
	**/
	public static function isValid(siret:String):Bool {
		if (siret == null) return false;
		if (!~/^[0-9]{14}$/.match(siret)) return false;
		if (siret.substr(0, 9) == LA_POSTE_SIREN) return digitSum(siret) % 5 == 0;
		return luhnSum(siret) % 10 == 0;
	}

	/**
		Un SIREN (9 chiffres) saisi à la place du SIRET, sans le NIC de l'établissement.
	**/
	public static function looksLikeSiren(siret:String):Bool {
		if (siret == null) return false;
		return ~/^[0-9]{9}$/.match(siret);
	}

	static function digitSum(siret:String):Int {
		var sum:Int = 0;
		for (i in 0...siret.length) sum += siret.charCodeAt(i) - 48;
		return sum;
	}

	static function luhnSum(siret:String):Int {
		var sum:Int = 0;
		for (i in 0...siret.length) {
			var digit:Int = siret.charCodeAt(siret.length - 1 - i) - 48;
			if (i % 2 == 1) {
				digit *= 2;
				if (digit > 9) digit -= 9;
			}
			sum += digit;
		}
		return sum;
	}
}
