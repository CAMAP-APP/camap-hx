package controller;
import Common;
import db.Catalog;
import db.MultiDistrib;
import db.UserOrder;
import service.OrderService;
import sugoi.Web;
import tink.core.Error;

class Contract extends Controller
{

	public function new() 
	{
		super();
		view.nav = ["contractadmin"];
	}
	
	//retrocompat
	@logged
	public function doDefault(){
		throw Redirect("/history");
	}

	/**
		1- define the vendor (neo module : camap-ts vendorSearch)
	**/
	@logged @tpl("neo.mtt")
	function doDefineVendor(?type=1){
		if (!app.user.canManageAllContracts()) throw Error('/', t._("Forbidden action"));

		view.containerId = "vendorSearch";
		view.module = "vendorSearch";
		view.args = { groupId: app.user.getGroup().id };
	}

	/**
		2- create vendor (neo module : camap-ts vendorCreate)
		Le nom cherché est lu dans l'url (?name=) par le module.
	**/
	@logged @tpl("neo.mtt")
	public function doInsertVendor(?name:String) {
		if (!app.user.canManageAllContracts()) throw Error('/', t._("Forbidden action"));

		view.containerId = "vendorCreate";
		view.module = "vendorCreate";
		view.args = { groupId: app.user.getGroup().id };
	}

	/**
		3- Select CSA Variable / CSA Constant Contract (neo module : camap-ts catalogTypeChoice)
	**/
	@logged @tpl("neo.mtt")
	function doInsertChoose(vendor:db.Vendor) {
		checkCanCreateCatalog(vendor);

		view.containerId = "catalogTypeChoice";
		view.module = "catalogTypeChoice";
		view.args = {vendorId: vendor.id};
	}

	/**
		4 - create the contract (neo module : camap-ts catalogCreate)
	**/
	@logged @tpl("neo.mtt")
	function doInsert(vendor:db.Vendor, ?type = 1) {
		checkCanCreateCatalog(vendor);

		view.containerId = "catalogCreate";
		view.module = "catalogCreate";
		view.args = {groupId: app.user.getGroup().id, vendorId: vendor.id, type: type};
	}

	function checkCanCreateCatalog(vendor:db.Vendor):Void {
		if (!app.user.canManageAllContracts())
			throw Error('/', t._("Forbidden action"));
		if (vendor.isDisabled())
			throw Error("/contract/defineVendor/", "Ce producteur est désactivé. Raison : " + vendor.getDisabledReason());
	}

	/**
	* Edit var orders for shop mode without payments.
	*/
	@logged @tpl("contract/editVarOrders.mtt")
	function doEditVarOrders(distrib:db.MultiDistrib) {
		var basket = distrib.getUserBasket(app.user);
		
		// cannot edit order if date is in the past
		if (Date.now().getTime() > distrib.getDate().getTime()) {
			
			var msg = t._("This delivery has already taken place, you can no longer modify the order.");
			if (app.user.isContractManager()) msg += t._("<br/>As the manager of the catalog you can modify the order from this page: <a href='/contractAdmin'>Catalog management</a>");
			
			throw Error("/account", msg);
		}
		
		// Il faut regarder le contrat de chaque produit et verifier si le contrat est toujours ouvert à la commande.		
		/*var d1 = new Date(date.getFullYear(), date.getMonth(), date.getDate(), 0, 0, 0);
		var d2 = new Date(date.getFullYear(), date.getMonth(), date.getDate(), 23, 59, 59);
		var cids = Lambda.map(app.user.getGroup().getActiveContracts(true), function(c) return c.id);
		var distribs = db.Distribution.manager.search(($catalogId in cids) && $date >= d1 && $date <=d2 , false);
		var orders = db.UserOrder.manager.search($userId==app.user.id && $distributionId in Lambda.map(distribs,function(d)return d.id)  );*/
		var orders = basket.getOrders(Catalog.TYPE_VARORDER);
		view.orders = service.OrderService.prepare(orders);
		view.date = distrib.getDate();
		
		//form check
		if (checkToken()) {
			
			var orders_out = [];

			for (k in app.params.keys()) {
				var param = app.params.get(k);
				if (k.substr(0, "product".length) == "product") {
					
					//trouve le produit dans userOrders
					var pid = Std.parseInt(k.substr("product".length));
					var order = Lambda.find(orders, function(uo) return uo.product.id == pid);
					if (order == null) throw t._("Error, could not find the order");
					
					var q = Std.parseInt(param);					
					
					var quantity = Math.abs( q==null?0:q );

					if ( order.distribution.canOrderNow() ) {
						//met a jour la commande
						var o = OrderService.edit(order, quantity);
						if(o!=null) orders_out.push( o );
					}					
				}
			}

			basket.lock();
		 	var newTotal = basket.getOrdersTotal();
			basket.total = newTotal;
			basket.update();

			var orderOp = basket.getOrderOperation(false);
			orderOp.lock();
			orderOp.amount = -newTotal;
			orderOp.update();
			
			service.SubscriptionService.updateTotalOperations(orders_out);

			app.event(MakeOrder(orders_out));
				
			throw Ok("/history", t._("Your order has been updated"));
		}
	}
}
