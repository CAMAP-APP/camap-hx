package controller.admin;

class Vendor extends controller.Controller {
	public function new() {
		super();
	}

	/**
	 * Recherche de producteurs dans toute la base ; sans recherche, liste les producteurs désactivés
	 */
	@admin @tpl("admin/vendor/default.mtt")
	public function doDefault(?args:{?search:String}) {
		var search:String = args == null || args.search == null ? "" : StringTools.trim(args.search);
		view.search = search;

		if (search == "") {
			// SQL brut : la macro SPOD ne résout pas le type enum de $disabled
			view.vendors = db.Vendor.manager.unsafeObjects("SELECT * FROM Vendor WHERE disabled IS NOT NULL ORDER BY name", false);
			view.onlyDisabled = true;
			return;
		}

		var id:Null<Int> = Std.parseInt(search);
		var like = "%" + search + "%";
		view.vendors = db.Vendor.manager.search(($id == id
			|| $name.like(like)
			|| $peopleName.like(like)
			|| $email.like(like)
			|| $city.like(like)
			|| $zipCode.like(like)
			|| $companyNumber.like(like)), {orderBy: name, limit: 200}, false);
		view.onlyDisabled = false;
	}

	/**
	 * Fiche d'un producteur
	 */
	@admin @tpl("admin/vendor/view.mtt")
	public function doView(vendor:db.Vendor) {
		view.vendor = vendor;
		view.catalogs = vendor.getActiveContracts();
		view.reasons = db.Vendor.getDisabledReasonLabels();
		view.canEdit = app.user.canManageVendor(vendor);
		checkToken();
	}

	/**
	 * Active ou désactive un producteur. reason vide = actif, sinon index de DisabledReason
	 */
	@admin
	public function doSetDisabled(vendor:db.Vendor, args:{?reason:String}) {
		if (!checkToken())
			throw Error('/admin/vendor/view/${vendor.id}', "Jeton invalide, recommencez.");

		var reasonIndex:Null<Int> = args.reason == null || args.reason == "" ? null : Std.parseInt(args.reason);
		var allowed = db.Vendor.getDisabledReasonLabels().map(r -> r.value);
		if (reasonIndex != null && !Lambda.has(allowed, reasonIndex))
			throw Error('/admin/vendor/view/${vendor.id}', "Raison inconnue.");

		// requête directe : vendor.update() refuse les fiches à l'email absent ou invalide,
		// fréquentes chez les producteurs qu'on désactive
		var value = reasonIndex == null ? "NULL" : Std.string(reasonIndex);
		sys.db.Manager.cnx.request('UPDATE Vendor SET disabled = $value WHERE id = ${vendor.id}');

		var message = reasonIndex == null ? "Producteur réactivé" : "Producteur désactivé";
		throw Ok('/admin/vendor/view/${vendor.id}', message);
	}
}
