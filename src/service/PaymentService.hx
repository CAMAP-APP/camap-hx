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
	/** The accounts of a catalog are closed this number of days after its end, same value as in camap-common (camap-ts) **/
	static inline var PAYMENTS_CLOSING_DAYS = 180;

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
	 * Update the balance of a member : payments minus orders, for the catalogs of the group whose accounts are not closed.
	 * Same rules as PaymentsService.getUserBalance() and SubscriptionSharesService.getShares() in camap-ts.
	 */
	public static function updateUserBalance(user:db.User, group:db.Group) {
		var ua = db.UserGroup.getOrCreate(user, group);
		ua.balance = computeUserBalance(user.id, group.id);
		ua.update();
	}

	static function computeUserBalance(userId:Int, groupId:Int):Float {
		var cnx = sys.db.Manager.cnx;
		var closingLimit = cnx.quote(DateTools.delta(Date.now(), -DateTools.days(PAYMENTS_CLOSING_DAYS)).toString());
		// a former second member keeps the operations of their share
		var subscriptions = cnx.request('SELECT s.id FROM Subscription s
			INNER JOIN Catalog c ON c.id = s.catalogId
			WHERE c.groupId = $groupId
			AND (c.paymentsClosed = 0 OR (c.paymentsClosed IS NULL AND c.endDate >= $closingLimit))
			AND (s.userId = $userId OR s.userId2 = $userId OR s.id IN (
				SELECT o.subscriptionId FROM Operation o WHERE o.userId = $userId AND o.groupId = $groupId AND o.subscriptionId IS NOT NULL
			))').results();
		if (subscriptions.length == 0)
			return 0;
		var ids = subscriptions.map(row -> row.id).join(",");

		var payments = cnx.request('SELECT SUM(o.amount) FROM Operation o
			INNER JOIN Subscription s ON s.id = o.subscriptionId
			WHERE o.subscriptionId IN ($ids) AND o.type = ${db.Operation.OperationType.Payment.getIndex()}
			AND IF(s.splitPayments = 1, o.userId, s.userId) = $userId').getFloatResult(0);

		// the basket goes to the second member : same rule as UserOrder.getWhosTurn()
		var isSecondMemberTurn = '(d.id IS NOT NULL AND
			((SELECT COUNT(*) FROM Distribution d2
				WHERE d2.catalogId = c.id AND d2.date >= c.startDate AND d2.date <= d.date) % 2 = 0) <> (d.invertTurns = 1) <> ((uo.flags & 1) = 1))';
		var amount = 'FLOOR(FLOOR(uo.quantity * uo.productPrice * 100 + 0.5) / 100 * (1 + IFNULL(uo.feesRate, 0) / 100) * 100 + 0.5) / 100';
		var orders = cnx.request('SELECT SUM($amount) FROM UserOrder uo
			INNER JOIN Subscription s ON s.id = uo.subscriptionId
			INNER JOIN Catalog c ON c.id = s.catalogId
			LEFT JOIN Distribution d ON d.id = uo.distributionId
			WHERE uo.subscriptionId IN ($ids) AND uo.quantity > 0
			AND IF(s.splitPayments = 1 AND uo.userId2 IS NOT NULL AND $isSecondMemberTurn, uo.userId2, s.userId) = $userId').getFloatResult(0);

		return Math.round((payments - orders) * 100) / 100;
	}
}
