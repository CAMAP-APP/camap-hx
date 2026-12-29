package controller.admin;

class Group extends controller.Controller
{

	public function new() {
		super();	
	}

	/**
		Recherche de groupes par numéro ou nom, département et statut (raison de désactivation, "active" ou "disabled")
	**/
	@admin
	@tpl("admin/group/default.mtt")
	function doDefault(?args:{?search:String, ?zipCodes:String, ?status:String}) {
		var search:String = args == null || args.search == null ? "" : StringTools.trim(args.search);
		var zipCodes:String = args == null || args.zipCodes == null ? "" : StringTools.trim(args.zipCodes);
		var status:String = args == null || args.status == null ? "" : args.status;
		var reasons = db.Group.getDisabledReasonLabels();
		var cnx = sys.db.Manager.cnx;
		var conditions = ["true"];

		if (search != "") {
			var condition = "g.name LIKE " + cnx.quote("%" + search + "%");
			if (~/^[0-9]+$/.match(search))
				condition += " OR g.id = " + search;
			conditions.push('($condition)');
		}

		var departments = zipCodes.split(",").map(Std.parseInt).filter(d -> d != null);
		if (departments.length > 0) {
			conditions.push("(" + departments.map(d -> '(p.zipCode >= ${d * 1000} AND p.zipCode <= ${d * 1000 + 999})').join(" OR ") + ")");
		}

		if (status == "active") {
			conditions.push("g.disabled IS NULL");
		} else if (status == "disabled") {
			conditions.push("g.disabled IS NOT NULL");
		} else if (Lambda.exists(reasons, r -> r.value == status)) {
			conditions.push("g.disabled = " + cnx.quote(status));
		}

		var sql = "SELECT g.*, p.name as pname, p.address1, p.address2, p.zipCode, p.country, p.city"
			+ " FROM `Group` g LEFT JOIN Place p ON g.placeId = p.id"
			+ " WHERE " + conditions.join(" AND ")
			+ " ORDER BY g.id ASC";
		var groups = Lambda.array(db.Group.manager.unsafeObjects(sql, false));

		view.groups = groups;
		view.total = groups.length;
		view.disabledCount = Lambda.count(groups, g -> g.isDisabled());
		view.search = search;
		view.zipCodes = zipCodes;
		view.status = status;
		view.reasons = reasons;
	}


	@admin
	@tpl("admin/group/view.mtt")
	function doView(group:db.Group) {
			
		view.group = group;
		
		if( app.params.get("roleIds")=="1" ){
			for( md in db.MultiDistrib.manager.search($distribStartDate > Date.now() && $group==group,true) ){
				var rids = [];
				for( d in md.getDistributions() ){
					for( role in service.VolunteerService.getRolesFromContract(d.catalog) ){
						rids.push(role.id);
					}
				}
				md.lock();
				md.volunteerRolesIds = rids.join(",");
				md.update();
			}
		}
	
		view.vendors = group.getActiveVendors();
		view.reasons = db.Group.getDisabledReasonLabels();
		checkToken();		
	}


	/**
		Active ou désactive un groupe. reason vide = actif, sinon une valeur de getDisabledReasonLabels()
	**/
	@admin
	public function doSetDisabled(group:db.Group, args:{?reason:String}) {
		if (!checkToken())
			throw Error('/admin/group/view/${group.id}', "Jeton invalide, recommencez.");

		var reason:Null<String> = args.reason == "" ? null : args.reason;
		if (reason != null && !Lambda.exists(db.Group.getDisabledReasonLabels(), r -> r.value == reason))
			throw Error('/admin/group/view/${group.id}', "Raison inconnue.");

		group.lock();
		group.disabled = reason;
		group.update();

		throw Ok('/admin/group/view/${group.id}', reason == null ? "Groupe réactivé" : "Groupe désactivé");
	}

	@admin
	public function doAddMe(g:db.Group){		
		var ua = app.user.makeMemberOf(g);
		throw Ok("/user/choose?group="+g.id, "Vous faites maintenant partie de " + ua.group.name);
	}

	@admin
	public function doDeleteGroup(a:db.Group) {
	
		if (checkToken()) {
			a.lock();
			a.delete();
			throw Ok("/admin/group/","Groupe effacé");
		}
	}

}