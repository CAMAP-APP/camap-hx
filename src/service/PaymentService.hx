package service;

import db.Basket.BasketStatus;
import db.Catalog;
import haxe.Json;
import db.Operation;
import Common;
import tink.core.Error;

enum PaymentContext {
	PCAll;
	PCManualEntry;
}

/**
 * Payment Service
 * @author web-wizard,fbarbut
 */
class PaymentService {
	/**
	 * Record a new payment operation
	 */
	public static function makePaymentOperation(user:db.User, group:db.Group, type:String, amount:Float, name:String, ?relation:db.Operation,?remoteOpId:String):db.Operation {
		if (type == payment.OnTheSpotPayment.TYPE) {
			if (relation != null) {
				var relatedPaymentOperations = relation.getRelatedPayments();
				for (operation in relatedPaymentOperations) {
					if (operation.getData().type == payment.OnTheSpotPayment.TYPE
						|| Lambda.has(payment.OnTheSpotPayment.getPaymentTypes(), operation.getData().type)) {
						// if we already had an onTheSpot payment, lets reuse it.
						return updatePaymentOperation(user, group, operation, amount);
					}
				}
			}
		}

		var operation = new db.Operation();
		operation.amount = amount;
		operation.date = Date.now();
		operation.name = name;
		operation.group = group;
		operation.pending = true;
		operation.user = user;
		operation.type = Payment;
		var data:PaymentInfos = {type: type};
		if (remoteOpId != null) {
			data.remoteOpId = remoteOpId;
		}
		operation.setData(data);
		if (relation != null)
			operation.relation = relation;
		operation.insert();

		service.PaymentService.updateUserBalance(user, group);

		return operation;
	}

	/**
	 * Update a payment operation
	 */
	public static function updatePaymentOperation(user:db.User, group:db.Group, operation:db.Operation, amount:Float):db.Operation {
		operation.lock();
		operation.amount += Math.abs(amount);
		operation.update();
		service.PaymentService.updateUserBalance(user, group);
		return operation;
	}

	/**
	 * Create a new order operation
	 */
	 public static function makeOrderOperation( orders : Array<db.UserOrder>, basket : db.Basket ) {
		
		if (orders == null) throw "orders are null";
		if (orders.length == 0) throw "no orders";
		if (orders[0].user == null ) throw "no user in order";

		//check that we dont have a mix of variable and CSA
		var catalog = orders[0].product.catalog;
		for (o in orders) {
			if (o.product.catalog.type != catalog.type)
				throw new Error("Cannot record an order operation with catalogs of different types");
		}

		var t = sugoi.i18n.Locale.texts;

		var _amount = 0.0;
		for (o in orders) {
			var a = o.quantity * o.productPrice;
			//plus fees
			a = a + a * (o.feesRate / 100);
			//neko float bug
			a = Std.string(a).parseFloat();
			//round
			_amount += Math.round(a*100)/100;
		}

		var op = new db.Operation();
		var user = orders[0].user;
		var group = catalog.group;
		
		if (basket == null)
			throw new Error("variable orders should have a basket");
		if (basket.user.id != user.id)
			throw new Error("user and basket mismatch");

		// varying orders
		var date = App.current.view.dDate(orders[0].distribution.date);
		op.name = t._("Order for ::date::", {date: date});
		op.amount = 0 - _amount;
		op.date = Date.now();
		op.type = VOrder;
		op.basket = basket;
		op.user = user;
		op.group = group;
		op.pending = false;

		op.insert();
		updateUserBalance(op.user, op.group);
		return op;
	}

	/**
	 * update an order operation
	 */
	public static function updateOrderOperation(op:db.Operation, orders:Array<db.UserOrder>, ?basket:db.Basket) {
		op.lock();
		var t = sugoi.i18n.Locale.texts;

		//dont forget to round !!
		var _amount = 0.0;
		for (o in orders) {
			var a = o.quantity * o.productPrice;
			//plus fees
			a = a + a * (o.feesRate / 100);
			//neko float bug
			a = Std.string(a).parseFloat();
			//round
			_amount += Math.round(a*100)/100;
		}

		var contract = orders[0].product.catalog;
		if (contract.type == db.Catalog.TYPE_CONSTORDERS) {
			// Constant orders
			var dNum = contract.getDistribs(false).length;
			op.name = "" + contract.name + " (" + contract.vendor.name + ") " + dNum + " " + t._("deliveries");
			op.amount = dNum * (0 - _amount);
		} else {
			if (basket == null)
				throw "varying contract orders should have a basket";
			op.amount = 0 - _amount;
		}

		// op.date = Date.now();	//leave original date
		op.update();
		service.PaymentService.updateUserBalance(op.user, op.group);
		return op;
	}
	
	
	/**
		Create/update the needed order operations and returns the related operations.
		Can handle orders happening on different multidistribs.
		Orders are supposed to be from the same user.
	 */
	public static function onOrderConfirm( orders:Array<db.UserOrder> ) : Array<db.Operation> { 

		var out = [];
	
		//make sure we dont have null orders in the array
		orders = orders.filter( o -> return o!=null );
		if (orders.length == 0) return null;
		
		for( o in orders){
			if(o.user==null){
				throw new Error("order "+o.id+" has no user");
			} 
			
			if(o.user.id!=orders[0].user.id){
				throw new Error("Those orders are from different users");
			}
		}

		var user = orders[0].user;
		var group = orders[0].product.catalog.group;
		
		// varying contract :
		// manage separatly orders which occur at different dates
		var ordersGroup = null;
		try {
			ordersGroup = tools.ObjectListTool.groupOrdersByKey(orders);
		} catch (e:Dynamic) {
			App.current.logError(service.OrderService.prepare(orders));
			neko.Lib.rethrow(e);
		}
		
		for ( orders in ordersGroup ) {
			
			//find basket
			var basket = null;
			for (o in orders) {
				if (o.basket != null) {
					basket = o.basket;
					break;
				}
			}

			var distrib = basket.multiDistrib;

			// get all orders for the same multidistrib, in order to update related operation.
			var allOrders = distrib.getUserOrders(user, db.Catalog.TYPE_VARORDER);

			// existing transaction
			var existing = basket.getOrderOperation(false);

			var op;
			if (existing != null) {
				op = updateOrderOperation(existing, allOrders, basket);
			} else {
				op = makeOrderOperation(allOrders, basket);
			}
			out.push(op);

			// delete order and payment operations if sum of orders qt is 0
			/*var sum = 0.0;
				for ( o in allOrders) sum += o.quantity;
				if ( sum == 0 ) {
					existing.delete();
					op.delete();
			}*/
		}
			
		return out;
	}

	/**
	 * Retuns an array of payment types depending on the use case
	 * @param context
	 * @param group
	 * @return Array<payment.PaymentType>
	 */
	public static function getPaymentTypes(context: PaymentContext, ?group: db.Group) : Array<payment.PaymentType>
	{
		var out : Array<payment.PaymentType> = [];

		switch(context)
		{
			//every payment type
			case PCAll:
				var types = [
					new payment.Cash(),
					new payment.Check(),
					new payment.Transfer(),	
					new payment.OnTheSpotPayment(),
					new payment.OnTheSpotCardTerminal()						
				];
				var e = App.current.event(GetPaymentTypes({types:types}));
				out = switch(e) {
						case GetPaymentTypes(d): d.types;
						default : null;
					}

			//when a coordinator does a manual refund or adds manually a payment
			case PCManualEntry:
				//Exclude the virtual "on the spot" payment
				out = getPaymentTypes(PCAll).filter(p -> p.type != payment.OnTheSpotPayment.TYPE);
		}
		return out;
	}

	/**
	 * update user balance
	 */
	public static function updateUserBalance(user:db.User, group:db.Group) {
		var ua = db.UserGroup.getOrCreate(user, group);
		//do not count pending payments
		//var b = sys.db.Manager.cnx.request('SELECT SUM(amount) FROM Operation WHERE userId=${user.id} and groupId=${group.id} and !(type=2 and pending=1)').getFloatResult(0);
		/**
		* Rectification des soldes: Suppressions de toutes les opérations dont subscription.endDate < 1 janvier 2021	
		**/
		var b = sys.db.Manager.cnx.request('SELECT SUM(Operation.amount) FROM Operation, Subscription WHERE Operation.userId=${user.id} and Operation.groupId=${group.id} and Operation.subscriptionId = Subscription.id and year(Subscription.startDate) > 2022').getFloatResult(0);
		b = Math.round(b * 100) / 100;
		ua.balance = b;
		ua.update();
	}


}
