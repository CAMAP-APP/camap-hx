package controller;

import haxe.Json;
import db.Catalog;
import haxe.crypto.Md5;
import service.VendorService;
import sugoi.form.Form;
import sugoi.tools.Utils;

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

	@logged
	@tpl('vendor/addimage.mtt')
	function doAddImage(vendor:db.Vendor) {
		if (!app.user.canManageVendor(vendor))
			throw Error("/contractAdmin", "Vous n'avez pas les droits de modification de ce producteur");
		if (vendor.isLockedFor(app.user, true))
			throw Error("/vendor/dashboard", "Votre compte producteur est désactivé : vous ne pouvez plus modifier ses informations.");
		view.vendor = vendor;
	}

	@logged
	@tpl('form.mtt')
	function doEdit(vendor:db.Vendor) {
		if (!app.user.canManageVendor(vendor))
			throw Error("/contractAdmin", "Vous n'avez pas les droits de modification de ce producteur");
		if (vendor.isLockedFor(app.user, true))
			throw Error("/vendor/dashboard", "Votre compte producteur est désactivé : vous ne pouvez plus modifier ses informations.");

		var form = VendorService.getForm(vendor);

		if (form.isValid()) {
			vendor.lock();
			try {
				vendor = VendorService.update(vendor, form.getDatasAsObject());
				vendor.update();
				throw Ok('/contractAdmin', t._("This supplier has been updated"));
			} catch (e:tink.core.Error) {
				// pas de redirection : le formulaire réaffiché garde la saisie
				app.session.addMessage(e.message, true);
			}
		}

		// ajoutés seulement à l'affichage, pour ne pas s'empiler après un enregistrement refusé
		app.session.addMessage("Attention, les fiches producteurs sont partagées entre les AMAP, n'ajoutez pas d'informations propres à votre AMAP.");

		app.session.addMessage("Les producteurs peuvent à présent prendre le contrôle de leur fiche producteur : pour cela, assurez-vous que l'email soit le même que celui utilisé par le producteur sur son compte CAMAP.");

		if (vendor.isDisabled()) {
			app.session.addMessage('<b> Ce producteur est désactivé.</b>  ${vendor.getDisabledReason()}', true);
		}

		view.form = form;
	}
}
