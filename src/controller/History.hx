package controller;
import Common;
import db.Operation;
import db.Subscription;
import service.OrderService;
import service.SubscriptionService;

using Std;

class History extends Controller
{

	public function new()
	{
		super();
	}
	
	/**
	 * "Mes contrats" page (neo module : camap-ts myContracts)
	 */
	@logged
	@tpl("neo.mtt")
	function doDefault() {
		var group = app.user.getGroup();
		if (group == null || db.UserGroup.get(app.user, group) == null)
			throw Error("/", t._("You are not a member of this group"));

		view.containerId = "myContracts";
		view.module = "myContracts";
		view.args = {groupId: group.id};
	}

	/**
		A subscription can be seen by its members, the managers of its catalog and the managers of the members of its group
	**/
	function checkSubscriptionAccess( subscription:Subscription ):Void {
		var userId = app.user.id;
		if (subscription.user.id == userId) return;
		if (subscription.user2 != null && subscription.user2.id == userId) return;
		if (app.user.canManageContract(subscription.catalog)) return;
		var group = app.user.getGroup();
		if (group != null && subscription.catalog.group.id == group.id && app.user.canAccessMembership()) return;
		throw Error("/", t._("Access forbidden"));
	}

	/**
		View a basket in a popup
	**/
	@logged
	@tpl('history/basket.mtt')
	function doBasket(basket : db.Basket, ?type:Int){
		view.basket = basket;
		view.orders = service.OrderService.prepare(basket.getOrders(type));
		view.print = app.params["print"]!=null;
	}

	/**
		view orders of current user for a catalog
	**/
	@logged
	@tpl("history/csaorders.mtt")
	function doOrders( catalog:db.Catalog ) {
		
		var ug = db.UserGroup.get(app.user, app.user.getGroup());
		if (ug == null) throw Error("/", t._("You are not a member of this group"));
	
		var	catalogDistribs = db.Distribution.manager.search( $catalog == catalog , { orderBy : date }, false ).array();
		view.distribs = catalogDistribs;
		view.prepare = OrderService.prepare;
		view.catalog = catalog;
		view.now = Date.now();
		view.member = app.user;
	}

	/**
		view orders of a subscription
	**/
	@logged
	@tpl("history/csaorders.mtt")
	function doSubscriptionOrders( sub : Subscription ) {
		checkSubscriptionAccess(sub);
		
		var ug = db.UserGroup.get(app.user, app.user.getGroup());
		if (ug == null) throw Error("/", t._("You are not a member of this group"));
	
		view.distribs = SubscriptionService.getSubscriptionDistributions(sub,"allIncludingAbsences");
		view.prepare = OrderService.prepare;
		view.catalog = sub.catalog;
		view.now = Date.now();
		view.member = sub.user;
	}
	
	@logged
	@tpl("history/subscriptionpayments.mtt")
	function doSubscriptionPayments( subscription : db.Subscription ) {
		checkSubscriptionAccess(subscription);
		
		var ug = db.UserGroup.get(app.user, app.user.getGroup());
		if (ug == null) throw Error("/", t._("You are not a member of this group"));

		var user = subscription.user;
		view.subscriptionTotal = service.SubscriptionService.createOrUpdateTotalOperation( subscription );		
		view.payments = db.Operation.manager.search( $subscription == subscription && $type == OperationType.Payment, { orderBy : -date }, false );
		view.member = user;
		view.subscription = subscription;
		
	}
	
}