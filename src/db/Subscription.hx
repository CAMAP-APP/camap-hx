package db;

import db.Operation.OperationType;
import service.SubscriptionService;
import sys.db.Object;
import sys.db.Types;

/**
	What a member owes and has paid for a subscription
**/
typedef SubscriptionShare = {
	user:db.User,
	ordersTotal:Float,
	paymentsTotal:Float,
	balance:Float
}

class Subscription extends Object {
	public var id:SId;
	@formPopulate("populate") @:relation(userId) public var user:db.User;
	@hideInForms @:relation(userId2) public var user2:SNull<db.User>;
	@:relation(catalogId) public var catalog:db.Catalog;
	public var startDate:SDateTime;
	public var endDate:SDateTime;
	// @hideInForms public var isPaid : SBool;
	public var defaultOrders:SNull<SText>;
	public var absentDistribIds:SNull<SText>;

	/**
		Each member of an alternated subscription owes and pays their own baskets.
		Set on creation, false for the former subscriptions : their holder owes everything.
	**/
	@hideInForms public var splitPayments:SBool;

	public function populate() {
		return App.current.user.getGroup().getMembersFormElementData();
	}

	public function paid():Bool {
		if (this.id == null)
			return false;
		return !getShares().exists(share -> share.balance < 0);
	}

	/**
		get total cost of subscription orders
		No optional argument here: the templates call this method, and Templo requires all the arguments.
	**/
	public function getTotalPrice():Float {
		return getTotalPriceWithout(null);
	}

	/**
		Same total, leaving out a distribution
	**/
	function getTotalPriceWithout(without:Null<db.Distribution>):Float {
		if (this.id == null)
			return 0;
		var totalPrice:Float = 0;
		for (order in db.UserOrder.manager.search($subscription == this, false)) {
			if (without != null && order.distribution != null && order.distribution.id == without.id)
				continue;
			totalPrice += Formatting.roundTo(order.quantity * order.productPrice, 2);
		}
		return Formatting.roundTo(totalPrice, 2);
	}

	/**
		get total of payment operations linked to this subscription
	**/
	public function getPaymentsTotal():Float {
		if (this.id == null)
			return 0;
		var paymentsTotal:Float = 0;
		var operations = splitPayments ? db.Operation.manager.search($subscription == this && $type == Payment, null,
			false) : db.Operation.manager.search($user == user && $subscription == this && $type == Payment, null, false);
		for (operation in operations) {
			paymentsTotal += Formatting.roundTo(operation.amount, 2);
		}
		return Formatting.roundTo(paymentsTotal, 2);
	}

	/**
		get subscription balance
	**/
	public function getBalance():Float {
		return Formatting.roundTo(this.getPaymentsTotal() - this.getTotalPrice(), 2);
	}

	/**
		Get what each member owes and has paid, the holder first.
		Same rules as SubscriptionSharesService.getShares() in camap-ts.
		No optional argument here: the templates call this method, and Templo requires all the arguments.
	**/
	public function getShares():Array<SubscriptionShare> {
		return getSharesWithout(null);
	}

	/**
		Same shares, as if a distribution had been removed
	**/
	public function getSharesWithout(without:Null<db.Distribution>):Array<SubscriptionShare> {
		if (this.id == null)
			return [];

		var newShare = function(member:db.User):SubscriptionShare {
			return {user: member, ordersTotal: 0.0, paymentsTotal: 0.0, balance: 0.0};
		}
		var holderShare = newShare(user);
		var shares = [holderShare];
		if (!splitPayments) {
			holderShare.ordersTotal = getTotalPriceWithout(without);
			holderShare.paymentsTotal = getPaymentsTotal();
		} else {
			var getShare = function(member:db.User):SubscriptionShare {
				var share = shares.find(s -> s.user.id == member.id);
				if (share == null) {
					share = newShare(member);
					shares.push(share);
				}
				return share;
			}
			if (user2 != null)
				getShare(user2);

			for (order in getOrdersByMember(without))
				getShare(order.member).ordersTotal += order.amount;
			for (payment in db.Operation.manager.search($subscription == this && $type == Payment, null, false))
				getShare(payment.user).paymentsTotal += Formatting.roundTo(payment.amount, 2);
		}

		for (share in shares) {
			share.ordersTotal = Formatting.roundTo(share.ordersTotal, 2);
			share.paymentsTotal = Formatting.roundTo(share.paymentsTotal, 2);
			share.balance = Formatting.roundTo(share.paymentsTotal - share.ordersTotal, 2);
		}
		return shares;
	}

	/**
		Get the amount of each order with the member who gets the basket.
		Same rule as UserOrder.getWhosTurn(), with a single query for all the distributions.
	**/
	function getOrdersByMember(?without:db.Distribution):Array<{member:db.User, amount:Float}> {
		var orders = db.UserOrder.manager.search($subscription == this, false).array();
		if (without != null)
			orders = orders.filter(order -> order.distribution == null || order.distribution.id != without.id);
		var distributionDates = new Array<Float>();
		if (orders.exists(order -> order.user2 != null)) {
			var catalogStartDate = catalog.startDate;
			distributionDates = db.Distribution.manager.search($catalog == this.catalog && $date >= catalogStartDate, false)
				.array()
				.filter(d -> without == null || d.id != without.id)
				.map(d -> d.date.getTime());
		}
		return orders.map(function(order) {
			var member = user;
			if (order.user2 != null && order.distribution != null) {
				var distributionDate = order.distribution.date.getTime();
				var isEven = distributionDates.count(date -> date <= distributionDate) % 2 == 0;
				var isSecondMemberTurn = isEven != order.distribution.invertTurns;
				if (isSecondMemberTurn != order.hasInvertSharedOrder())
					member = order.user2;
			}
			return {member: member, amount: Formatting.roundTo(order.quantity * order.productPrice, 2)};
		});
	}

	/**
		Get what a member owes and has paid, null if they do not pay for this subscription
	**/
	public function getMemberShare(member:db.User):Null<SubscriptionShare> {
		return getShares().find(share -> share.user.id == member.id);
	}

	/**
		Get what is shown to a user : their share, or the one of the holder if they do not pay
	**/
	public function getShareFor(viewer:db.User):SubscriptionShare {
		var shares = getShares();
		var share = shares.find(s -> s.user.id == viewer.id);
		return share == null ? shares[0] : share;
	}

	/**
		get the positive amount required to settle the account
	**/
	public function getSettlement():Float {
		var balance = this.getBalance();
		if (balance < 0)
			return Formatting.roundTo(-balance, 2);
		return 0;
	}

	public function getDefaultOrders(?filterByProductId:Int):Array<CSAOrder> {
		if (this.defaultOrders == null)
			return [];

		var defaultOrders:Array<CSAOrder> = haxe.Json.parse(this.defaultOrders);
		if (filterByProductId != null) {
			return [defaultOrders.find(order -> return order.productId == filterByProductId)];
		}

		return defaultOrders;
	}

	public function getDefaultOrdersTotal():Float {
		if (this.defaultOrders == null)
			return 0;

		var defaultOrders:Array<{productId:Int, quantity:Float}> = haxe.Json.parse(this.defaultOrders);
		var totalPrice = 0.0;
		for (order in defaultOrders) {
			var product = db.Product.manager.get(order.productId, false);
			if (product != null && order.quantity != null && order.quantity != 0) {
				totalPrice += Formatting.roundTo(order.quantity * product.price, 2);
			}
		}

		return Formatting.roundTo(totalPrice, 2);
	}

	public function getDefaultOrdersToString():String {
		if (this.defaultOrders == null)
			return 'Aucune commande par défaut définie';

		var label:String = '';
		var defaultOrders:Array<{productId:Int, quantity:Float}> = haxe.Json.parse(this.defaultOrders);
		var totalPrice = 0.0;
		for (order in defaultOrders) {
			if (order.quantity == null || order.quantity == 0)
				continue;

			var product = db.Product.manager.get(order.productId, false);
			if (product != null) {
				label += tools.FloatTool.clean(order.quantity) + ' x ' + product.name + '<br />';
				totalPrice += Formatting.roundTo(order.quantity * product.price, 2);
			}
		}

		label += 'Total : ' + Formatting.roundTo(totalPrice, 2) + ' €';
		return label;
	}

	public function getAbsencesNb():Int {
		return getAbsentDistribIds().length;
	}

	/**
		get chosen absence distribs of this subscription
	**/
	public function getAbsentDistribIds():Array<Int> {
		if (this.absentDistribIds == null)
			return [];
		// a distribution may have been deleted since, when it was merged into another one
		var distribIds:Array<Int> = this.absentDistribIds.split(',').map(Std.parseInt).filter(id -> db.Distribution.manager.get(id, false) != null);
		if (distribIds.length > catalog.absentDistribsMaxNb) {
			// shorten list
			distribIds = distribIds.slice(0, catalog.absentDistribsMaxNb);
		}

		return distribIds;
	}

	/**
		Number of absences at a distribution. When distributions are merged, the absences follow them :
		each occurrence of the id is an absence for one of the baskets of this distribution.
	**/
	public function getAbsencesNbAt(distribution:db.Distribution):Int {
		return getAbsentDistribIds().count(id -> id == distribution.id);
	}

	/**
		Is there no basket at all at this distribution because of an absence ?
	**/
	public function isAbsentAt(distribution:db.Distribution):Bool {
		var absencesNb = getAbsencesNbAt(distribution);
		if (absencesNb == 0)
			return false;
		if (absencesNb >= distribution.quantities)
			return true;
		return !db.UserOrder.manager.search($subscription == this && $distribution == distribution, false).exists(order -> order.quantity > 0);
	}

	/**
		get the distribs without any basket because of an absence
	**/
	public function getAbsentDistribs():Array<db.Distribution> {
		var absentDistribIds = getAbsentDistribIds();
		if (absentDistribIds.length == 0)
			return [];
		return db.Distribution.manager.search($id in absentDistribIds, false).array().filter(isAbsentAt);
	}

	/**
		get the distribs with an absence and a basket anyway, since another distribution was merged into them
	**/
	public function getPartlyAbsentDistribIds():Array<Int> {
		var absentDistribIds = getAbsentDistribIds();
		if (absentDistribIds.length == 0)
			return [];
		return db.Distribution.manager.search($id in absentDistribIds, false).array().filter(d -> !isAbsentAt(d)).map(d -> d.id);
	}

	/**
		get subscription POSSIBLE absence distribs, including closed distributions
	**/
	public function getPossibleAbsentDistribs():Array<db.Distribution> {
		if (this.catalog.absencesStartDate == null)
			return [];

		// get all subscription distribs
		// keep only the distributions with no orders shifted from other distributions ($quantities == 1).
		// this is because the user would be absent on a distrib with multiple orders to retrieve: it would change de subscription content.
		// an absence chosen before another distribution was shifted there remains valid
		var absentDistribIds = getAbsentDistribIds();
		var subDistributions = db.Distribution.manager.search($catalog == this.catalog && $date >= this.startDate && $end <= this.endDate,
			{orderBy: date}, false).filter(d -> d.quantities == 1 || absentDistribIds.has(d.id));

		// keep only those who are in the absence period
		var out = [];
		for (d in subDistributions) {
			if (absentDistribIds.has(d.id)) {
				// the distribution may have been shifted out of this period
				out.push(d);
			} else if (this.catalog.absencesStartDate.getTime() <= d.date.getTime()
				&& d.date.getTime() <= this.catalog.absencesEndDate.getTime()) {
				out.push(d);
			}
		}
		return out;
	}

	override public function toString() {
		return 'Souscription #$id de ${user.getName()} à ${catalog.name}';
	}

	public static function getLabels() {
		var t = sugoi.i18n.Locale.texts;
		return [
			"user" => t._("Member"),
			"startDate" => t._("Start date"),
			"endDate" => t._("End date"),
			"absencesNb" => "Nombre d'absences",
			"absencesDates" => "Dates des absences"
		];
	}
}
