package controller;
import Common;
import db.Group;
import service.BridgeService;
import service.DistributionService;
import service.OrderService;
import service.SubscriptionService;
import service.WaitingListService;

/**
 * Groups
 */
class Group extends controller.Controller
{

	/**
	 * Public page of a group
	 */
	@tpl('group/view.mtt')
	function doDefault( group : db.Group ) {

		if(group.disabled!=null){
			throw Redirect("/group/disabled/"+group.id);
		}
		
		if ( group.regOption == db.Group.RegOption.Open ) {

			if (app.session.data == null) app.session.data = {};
			app.session.data.amapId = group.id;
			/*
			throw Redirect("/");
			*/
		}
		
		var activeCatalogs = group.getActiveContracts().array();
		var subCountPerCatalog = new Map<db.Catalog, Int>();
		for (catalog in activeCatalogs) {
			subCountPerCatalog[catalog] = db.Subscription.manager.count($catalogId == catalog.id);
		};
		activeCatalogs.sort(function (a,b) {
			var bCount = subCountPerCatalog.exists(b) ? subCountPerCatalog[b] : 0;
			var aCount = subCountPerCatalog.exists(a) ? subCountPerCatalog[a] : 0;
			return bCount - aCount;
		});
		view.md = db.MultiDistrib.getNextMultiDistrib(group);
		view.group = group;
		view.contracts = activeCatalogs;
		view.pageTitle = group.name;
		group.getMainPlace(); //just to update cache

		var isMemberOfGroup = app.user == null ? false : app.user.isMemberOf(group); 
		view.isInWaitingList = app.user == null ? false : db.WaitingList.manager.select($amapId == group.id && $user == app.user);

		if ( app.user == null ) {
			service.UserService.prepareLoginBoxOptions(view,group);
		}	
		view.user = app.user;
		view.isMember = isMemberOfGroup;

		// Documents
		view.visibleGroupDocuments = group.getVisibleDocuments( isMemberOfGroup );
		var visibleCatalogsDocuments = new Map< Int, List<sugoi.db.EntityFile> >();
		for ( catalog in activeCatalogs ) {
			
			visibleCatalogsDocuments.set( catalog.id, catalog.getVisibleDocuments( app.user ) );
		}
		view.visibleCatalogsDocuments = visibleCatalogsDocuments;

		// Media
		var media : List<sugoi.db.EntityFile> = group.getVisibleMedia( isMemberOfGroup );
		view.media = media;

	}
	
	/**
	 * Register to a waiting list.
	 * the user can be logged or not !
	 */
	@tpl('form.mtt')
	function doList(group:db.Group){
		if ( app.user==null ) {
			throw Redirect("/group/"+group.id);
		}
		
		//checks
		if (group.regOption != db.Group.RegOption.WaitingList) throw Redirect("/group/" + group.id);
		if (app.user != null) {
			try{
				WaitingListService.canRegister(app.user,group);
			}catch(e:tink.core.Error){				
				throw Error("/group/" + group.id,e.message);
			}
		}
		
		//build form
		var form = new sugoi.form.Form("reg");				
		
		form.addElement(new sugoi.form.elements.TextArea("msg", t._("Leave a message")));
		
		if (form.isValid()){
			try{
				WaitingListService.registerToWl(app.user,group,form.getValueOf("msg"));
				throw Ok("/group/" + group.id,t._("Your subscription to the waiting list has been recorded. You will receive an e-mail as soon as your request is processed.") );
			}catch(e:tink.core.Error){
				throw Error("/group/list/" + group.id,e.message);
			}
			
		}
		
		view.title = t._("Subscription to \"::groupeName::\" waiting list", {groupeName:group.name});
		view.form = form;		
	}

	/**
		Cancel suscription request
	**/
	function doListCancel(group:db.Group){
		try{
			WaitingListService.removeFromWl(app.user,group);
		}catch(e:tink.core.Error){				
			throw Error("/group/" + group.id,e.message);
		}
		throw Ok("/group/" + group.id,t._("You've been removed from the waiting list"));
	}
	
	/**
		Creation of a group (neo module : camap-ts groupCreate).
		camap-ts checks the same right.
	**/
	@logged
	@tpl("neo.mtt")
	function doCreate():Void {
		if (!app.user.isAdmin()){
			throw Error("/","Vous ne pouvez pas créer de nouveau groupe.
			Vous devez faire une demande sur <a href=\"https://www.amap44.org/camap/\" target=_blank;>notre site</a> et nous vous contacterons.");
		}

		view.noGroup = true;
		view.containerId = "groupCreate";
		view.module = "groupCreate";
		view.args = {};
	}

	/**
		The group just created by camap-ts becomes the current one
	**/
	@logged
	function doCreated(group:db.Group):Void {
		if (!app.user.isAdmin()) throw Error("/", t._("Access forbidden"));

		app.session.data.amapId = group.id;
		app.session.data.newGroup = true;
		throw Redirect("/");
	}

	@tpl("group/csa.mtt")
	public function doCsa(args:{name:String}){
		view.groupName = args.name;
	}

	@tpl("group/map.mtt")
	public function doMap(?args:{?lat:Float,?lng:Float,?address:String}){

		view.container = "container-fluid";
		
		view.lat = args.lat;
		view.lng = args.lng;
		view.address = args.address;
	}

	@tpl("group/disabled.mtt")
	public function doDisabled(?group: db.Group){
		var group = group != null ? group : App.current.getCurrentGroup();
		if (group == null) throw Redirect("/");
		view.group = group;
	}
}
