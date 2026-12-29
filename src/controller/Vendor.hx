package controller;

class Vendor extends Controller {
	public function new() {
		super();
	}

	function doDefault() {
		throw Redirect("/home");
	}

	// asking for dispatch in first argument allows us to use BrowserRouter in front

	@tpl('neoPublic.mtt')
	function doView(d:haxe.web.Dispatch, vendor:db.Vendor) {
		if (vendor.isDisabled())
			throw Error("/", 'Ce producteur n\'est plus référencé. ${vendor.getDisabledReason()}');

		view.container = 'container-fluid';
		view.og = {
			path: 'vendor/view/${vendor.id}',
			description: vendor.desc,
			title: vendor.name
		}
		view.containerId = "vendorProfile";
		view.module = "vendorProfile";
		view.args = {
			vendor: vendor.getInfos(),
			basePath: '/vendor/view/${vendor.id}'
		};
	}

	@logged
	@tpl('neo.mtt')
	function doDashboard(d:haxe.web.Dispatch) {
		if (!app.user.isVendor())
			throw Redirect("/home");
		view.container = "container-fluid";
		view.noGroup = true;
		view.containerId = "vendorDashboard";
		view.module = "vendorDashboard";
		view.args = {
			basePath: '/vendor/dashboard'
		};
	}

	/**
		Confirme la revendication d'une fiche producteur (lien reçu à l'email de la fiche).
		La clé est contrôlée par camap-ts.
	**/
	@logged
	@tpl('neo.mtt')
	function doClaim(vendorId:Int, key:String) {
		// la clé est recopiée dans un script de la page
		if (!~/^[0-9a-f]+$/.match(key))
			throw Error("/home", "Lien invalide");

		view.noGroup = true;
		view.containerId = "vendorClaim";
		view.module = "vendorClaim";
		view.args = {
			vendorId: vendorId,
			claimKey: key
		};
	}

	/**
		Modification d'une fiche par un groupe (neo module : camap-ts vendorEdit).
		camap-ts contrôle les mêmes droits à l'enregistrement.
	**/
	@logged
	@tpl('neo.mtt')
	function doEdit(vendor:db.Vendor) {
		if (!app.user.canManageVendor(vendor))
			throw Error("/contractAdmin", "Vous n'avez pas les droits de modification de ce producteur");
		if (vendor.isLockedFor(app.user, true))
			throw Error("/vendor/dashboard", "Votre compte producteur est désactivé : vous ne pouvez plus modifier ses informations.");

		view.containerId = "vendorEdit";
		view.module = "vendorEdit";
		view.args = {
			vendorId: vendor.id,
			canEditEmail: vendor.canEditEmail(app.user),
			disabledReason: vendor.getDisabledReason()
		};
	}
}
