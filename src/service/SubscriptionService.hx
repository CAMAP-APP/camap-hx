package service;

import haxe.Json;
import db.Catalog;
import db.Group.RegOption;
import db.Operation.OperationType;
import db.Product;
import db.Subscription;
import service.PaymentService;
import tink.core.Error;

using Lambda;
using tools.DateTool;

enum SubscriptionServiceError {
	NoSubscription;
	PastDistributionsWithoutOrders;
	PastOrders;
	OverlappingSubscription;
	InvalidParameters;
	CatalogRequirementsNotMet;
}

typedef CSAOrder = {productId:Int, productPrice:Float, quantity:Float, ?userId2:Int, ?invertSharedOrder:Bool}

/**
	One flat row of the subscriptions CSV export (one row per subscription).
**/
typedef SubscriptionExportRow = {
	subscriptionId:Int,
	userId:Int,
	userName:String,
	userEmail:String,
	userPhone:String,
	user2Name:String, // "" when there is no co-holder
	vendorName:String,
	catalogId:Int,
	catalogName:String,
	startDate:String, // yyyy-mm-dd
	endDate:String, // yyyy-mm-dd
	totalPrice:String, // FR-formatted (comma decimal)
	paymentsTotal:String, // FR-formatted (comma decimal)
	balance:String, // FR-formatted (comma decimal)
	paid:String // "oui" / "non"
}

/**
 * Subscription service
 * @author web-wizard
 */
class SubscriptionService {
	public var adminMode:Bool;

	public function new() {}

	/**
		get subscriptions of a catalog
	**/
	public static function getCatalogSubscriptions(catalog:db.Catalog):Array<db.Subscription> {
		return db.Subscription.manager.search($catalogId == catalog.id, {orderBy: id}, false).array();
	}

	public static function getNewCatalogSubscriptions(catalog:db.Catalog, since:Date):Array<db.Subscription> {
		return db.Subscription.manager.search($catalogId == catalog.id && $startDate > since, {orderBy: id}, false).array();
	}

	/**
		Build the flat export rows (one per subscription) for the given catalogs.
		Pure function (no I/O) : the CSV formatting is left to the caller.
	**/
	public static function getSubscriptionsExportData(catalogs:Array<db.Catalog>):Array<SubscriptionExportRow> {
		var rows = new Array<SubscriptionExportRow>();
		for (catalog in catalogs) {
			for (sub in getCatalogSubscriptions(catalog)) {
				rows.push({
					subscriptionId: sub.id,
					userId: sub.user.id,
					userName: sub.user.getName(),
					userEmail: sub.user.email,
					userPhone: sub.user.phone == null ? "" : sub.user.phone,
					user2Name: sub.user2 == null ? "" : sub.user2.getName(),
					vendorName: catalog.vendor.name,
					catalogId: catalog.id,
					catalogName: catalog.name,
					startDate: sub.startDate == null ? "" : sub.startDate.toString().substr(0, 10),
					endDate: sub.endDate == null ? "" : sub.endDate.toString().substr(0, 10),
					totalPrice: Formatting.formatNum(sub.getTotalPrice()),
					paymentsTotal: Formatting.formatNum(sub.getPaymentsTotal()),
					balance: Formatting.formatNum(sub.getBalance()),
					paid: sub.paid() ? "oui" : "non"
				});
			}
		}
		return rows;
	}

	/**
		Get user active subscriptions in active catalogs
	**/
	public static function getActiveSubscriptions(user:db.User, group:db.Group):Array<db.Subscription> {
		var catalogIds = group.getActiveContracts(true).map(c -> return c.id);
		return db.Subscription.manager.search(($user == user || $user2 == user) && ($catalogId in catalogIds), false)
			.array()
			.filter(s -> (s.endDate.getTime() >= Date.now().getTime() && s.startDate.getTime() <= Date.now().getTime()));
	}

	/**
		Get the other not closed subscriptions that a member pays, for the same vendor
	**/
	public static function getUserVendorNotClosedSubscriptions(subscription:db.Subscription, member:db.User):Array<db.Subscription> {
		var notClosedSubscriptions = db.Subscription.manager.search(($user == member || ($user2 == member && $splitPayments == true))
			&& $endDate >= Date.now(), false).array();
		var vendorNotClosedSubscriptions = new Array<db.Subscription>();
		for (sub in notClosedSubscriptions) {
			if (sub.id != subscription.id && sub.catalog.vendor.id == subscription.catalog.vendor.id) {
				vendorNotClosedSubscriptions.push(sub);
			}
		}
		return vendorNotClosedSubscriptions;
	}

	/**
		get next open ditrib
	**/
	public static function getComingOpenDistrib(catalog:db.Catalog):db.Distribution {
		var now = Date.now();
		if (catalog.type == db.Catalog.TYPE_VARORDER) {
			return db.Distribution.manager.select($catalog == catalog && $date > now && $orderStartDate <= now && $orderEndDate > now, {orderBy: date}, false);
		} else {
			return db.Distribution.manager.select($catalog == catalog && $date > now && $orderEndDate > now, {orderBy: date}, false);
		}
	}

	public static function getOpenDistribsForSubscription(user:db.User, catalog:db.Catalog,
			currentOrComingSubscription:db.Subscription):Array<db.Distribution> {
		var openDistribs = new Array<db.Distribution>();

		if (currentOrComingSubscription != null) {
			openDistribs = getSubscriptionDistributions(currentOrComingSubscription, "open");
		} else {
			var now = Date.now();
			openDistribs = db.Distribution.manager.search($catalog == catalog && $orderStartDate <= now && $orderEndDate > now, {orderBy: date}, false)
				.array();
		}

		return openDistribs;
	}

	/**
		Get the subscription of a user, or else the alternated one where they are the second member
	**/
	public static function getCurrentOrComingSubscription(user:db.User, catalog:db.Catalog):db.Subscription {
		var comingOpenDistrib = getComingOpenDistrib(catalog);
		var fromDate = comingOpenDistrib != null ? comingOpenDistrib.date : Date.now();
		var subscription = db.Subscription.manager.select($user == user && $catalog == catalog && $endDate >= fromDate, false);
		if (subscription != null)
			return subscription;
		return db.Subscription.manager.select($user2 == user && $catalog == catalog && $endDate >= fromDate, false);
	}

	public static function getUserCatalogSubscriptions(user:db.User, catalog:db.Catalog):Array<db.Subscription> {
		if (user == null || user.id == null)
			throw new Error('Le membre que vous cherchez n\'existe pas');
		return db.Subscription.manager.search($user == user && $catalog == catalog, false).array();
	}

	/**
		Get subscription distributions.
		@param type : "all" returns all distribs of subscription - except absence distribs.
	**/
	public static function getSubscriptionDistributions(subscription:db.Subscription, ?type = 'all'):Array<db.Distribution> {
		if (subscription == null)
			throw new Error('La souscription n\'existe pas');

		var subscriptionDistribs = new List();
		if (type == "all" || type == "allIncludingAbsences") {
			subscriptionDistribs = db.Distribution.manager.search($catalog == subscription.catalog && $date >= subscription.startDate
				&& $end <= subscription.endDate, {
					orderBy: date
				}, false);
		} else if (type == "open") {
			var now = Date.now();
			subscriptionDistribs = db.Distribution.manager.search($catalog == subscription.catalog && $orderStartDate <= now && $orderEndDate > now
				&& $date >= subscription.startDate && $end <= subscription.endDate,
				{
					orderBy: date
				}, false);
		} else if (type == "past") {
			var now = Date.now();
			var endOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 23, 59, 59);
			subscriptionDistribs = db.Distribution.manager.search($catalog == subscription.catalog && $end <= endOfToday && $date >= subscription.startDate
				&& $end <= subscription.endDate, false);
		}

		if (type != "allIncludingAbsences" && subscriptionDistribs.length > 0 && subscription.catalog.hasAbsencesManagement()) {
			// remove absence distribs
			var absentDistribs = subscription.getAbsentDistribs();
			for (absentDistrib in absentDistribs) {
				subscriptionDistribs = subscriptionDistribs.filter(distrib -> distrib.id != absentDistrib.id);
			}
		}

		return subscriptionDistribs.array();
	}

	public static function getSubscriptionRemainingDistribsNb(subscription:db.Subscription):Int {
		if (subscription == null)
			return 0;

		var remainingSubscriptionDistribs = null;
		remainingSubscriptionDistribs = db.Distribution.manager.search($catalog == subscription.catalog && $date >= Date.now() && $end <= subscription.endDate,
			false);

		if (remainingSubscriptionDistribs.length != 0 && subscription.catalog.hasAbsencesManagement()) {
			var absentDistribs = subscription.getAbsentDistribs();
			for (absentDistrib in absentDistribs) {
				remainingSubscriptionDistribs = remainingSubscriptionDistribs.filter(distrib -> return distrib.id != absentDistrib.id);
			}
		}

		return remainingSubscriptionDistribs.length;
	}

	public static function getSubscriptionDistribsNb(subscription:db.Subscription, ?type:String, ?excludeAbsences = true):Int {
		if (subscription == null)
			throw new Error('La souscription n\'existe pas');

		var subscriptionDistribsNb = 0;
		if (type == null) {
			subscriptionDistribsNb = db.Distribution.manager.count($catalog == subscription.catalog && $date >= subscription.startDate
				&& $end <= subscription.endDate);
		} else if (type == "past") {
			var now = Date.now();
			var endOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 23, 59, 59);
			subscriptionDistribsNb = db.Distribution.manager.count($catalog == subscription.catalog && $date <= endOfToday
				&& $date >= subscription.startDate && $end <= subscription.endDate);
		}

		if (excludeAbsences) {
			subscriptionDistribsNb = subscriptionDistribsNb - subscription.getAbsencesNb();
		}

		return subscriptionDistribsNb;
	}

	/**
		Get all the userOrders of a subscription
	**/
	public static function getSubscriptionAllOrders(subscription:db.Subscription):Array<db.UserOrder> {
		if (subscription == null || subscription.id == null)
			return [];
		return db.UserOrder.manager.search($subscription == subscription, false).array();
	}

	/**
		Get contract constraints (no subscription for the current user)
	**/
	public static function getContractConstraints(catalog:db.Catalog):String {
		var label = '';
		if (catalog.isVariableOrdersCatalog()) {
			if (catalog.distribMinOrdersTotal > 0) {
				label += 'Commande minimum à chaque distribution d\'au moins ${catalog.distribMinOrdersTotal} €.';
			}

			if (catalog.catalogMinOrdersTotal > 0) {
				var catalogMinOrdersTotal = getCatalogMinOrdersTotal(catalog);
				label += '<br />Total des commandes sur la durée du contrat d\'au moins ${catalogMinOrdersTotal} €.';
				if (catalogMinOrdersTotal != catalog.catalogMinOrdersTotal) {
					label += '<br /><span class="disabled">A l\'origine ce minimum était de ${catalog.catalogMinOrdersTotal} € mais un prorata a été appliqué<br/>car des distributions ont déjà eu lieu.</span>';
				}
			}
		} else {
			label += "Contrat AMAP classique : votre commande est identique à chaque distribution.";
		}

		if (label == '')
			return null;
		return label;
	}

	/**
		Get contract constraints (no subscription for the current user)
	**/
	public static function getMinOrdersTotalPoportional(catalog:db.Catalog, subscription:db.Subscription):Float {
		if (catalog.isVariableOrdersCatalog() && catalog.catalogMinOrdersTotal > 0) {
			var catalogMinOrdersTotal = getCatalogMinOrdersTotal(catalog, subscription);
			return catalogMinOrdersTotal;
		}
		return 0;
	}

	/**
		Get constraints of a subscription
	**/
	public static function getSubscriptionConstraints(subscription:db.Subscription):String {
		var out = [];
		var catalog = subscription.catalog;
		if (catalog.isVariableOrdersCatalog()) {
			// requires ordering + distribMinOrdersTotal
			if (catalog.distribMinOrdersTotal > 0) {
				out.push('Commande minimum à chaque distribution d\'au moins ${catalog.distribMinOrdersTotal} €.');
			}

			// catalogMinOrdersTotal
			if (catalog.catalogMinOrdersTotal > 0) {
				var subscriptionDistribsNb = getSubscriptionDistribsNb(subscription, null, true);
				var catalogAllDistribsNb = db.Distribution.manager.count($catalog == catalog);
				var ratio = subscriptionDistribsNb / catalogAllDistribsNb;
				// safer to do a "floor" than a "round"
				var catalogMinOrdersTotal = Math.floor(ratio * catalog.catalogMinOrdersTotal);
				var label = 'Total des commandes sur la durée du contrat d\'au moins $catalogMinOrdersTotal€.';
				if (subscriptionDistribsNb < catalogAllDistribsNb) {
					label += '<br /><span class="disabled">Calculé au prorata de vos distributions : ${catalog.catalogMinOrdersTotal}€ x ($subscriptionDistribsNb/$catalogAllDistribsNb) = $catalogMinOrdersTotal€</span>';
				}
				out.push(label);
			}
		} else {
			var subscriptionOrders = subscription.getDefaultOrders();
			if (subscriptionOrders.length == 0)
				return null;
			var label = "";
			for (order in subscriptionOrders) {
				if (order.quantity == 0)
					continue;
				label += tools.FloatTool.clean(order.quantity) + ' x ' + StringTools.htmlEscape(Product.manager.get(order.productId).name) + '<br />';
			}
			label += "à chaque distribution.";
			out.push(label);
		}

		if (out.length == 0)
			return null;
		return out.join("<br/>");
	}

	/**
	 * Checks subscription validity
	 */
	function checkSubscriptionBeforeUpdate(subscription:db.Subscription, ?previousStartDate:Date) {
		// catalog must have the flag UsersCanOrder or user must have admin rights on catalog

		if (!subscription.catalog.hasOpenOrders() && !adminMode) {
			throw new Error("Les souscriptions à ce catalogue sont fermées. Veuillez contacter le coordinateur du contrat.");
		}

		// catalog should have distribs
		if (subscription.catalog.getDistribs().length == 0) {
			throw new Error("Ce catalogue n'a pas de distributions planifiées");
		}

		// startDate should be later than endDate
		if (subscription.startDate.getTime() >= subscription.endDate.getTime()) {
			throw TypedError.typed('La date de début de la souscription doit être antérieure à la date de fin.', InvalidParameters);
		}

		// If not admin : start date should be next unclosed distrib, or later, but not before.
		if (!adminMode) {
			var newSubscriptionStartDate = getNewSubscriptionStartDate(subscription.catalog);
			if (newSubscriptionStartDate == null) {
				throw TypedError.typed('Toutes les distributions futures sont déjà fermées, ou il n\'existe aucune distribution dans le futur.',
					InvalidParameters);
			}
			if (subscription.id == null) {
				// new sub
				if (subscription.startDate.getTime() < newSubscriptionStartDate.getTime()) {
					throw TypedError.typed('La date de début de la souscription ne doit pas être avant la date de la prochaine distribution : ${Formatting.dDate(newSubscriptionStartDate)}',
						InvalidParameters);
				}
			} else {
				// existing sub
				if (previousStartDate.toString() != subscription.startDate.toString()) {
					if (Date.now().getTime() <= subscription.startDate.getTime()
						&& subscription.startDate.getTime() < newSubscriptionStartDate.getTime()) {
						throw TypedError.typed('La date de début de la souscription ne doit pas être avant la date de la prochaine distribution : ${Formatting.dDate(newSubscriptionStartDate)}',
							InvalidParameters);
					}
				}
			}
		}

		var subName = ' (souscription de ${subscription.user.getName()})';

		// dates should be inside catalog dates
		var catalogStartDate = new Date(subscription.catalog.startDate.getFullYear(), subscription.catalog.startDate.getMonth(),
			subscription.catalog.startDate.getDate(), 0, 0, 0);
		var catalogEndDate = new Date(subscription.catalog.endDate.getFullYear(), subscription.catalog.endDate.getMonth(),
			subscription.catalog.endDate.getDate(), 23, 59, 59);
		if (subscription.startDate.getTime() < catalogStartDate.getTime()
			|| subscription.startDate.getTime() >= catalogEndDate.getTime()) {
			throw new Error('La date de début de la souscription doit être comprise entre les dates de début et de fin du catalogue.' + subName);
		}
		if (subscription.endDate.getTime() <= catalogStartDate.getTime() || subscription.endDate.getTime() > catalogEndDate.getTime()) {
			throw new Error('La date de fin de la souscription doit être comprise entre les dates de début et de fin du catalogue.' + subName);
		}

		// dates overlap check
		var subscriptions1;
		var subscriptions2;
		var subscriptions3;
		// We are checking that there is no existing subscription with an overlapping time frame for the same user and catalog
		if (subscription.id == null) { // We need to check there the id as $id != null doesn't work in the manager.search

			// Looking for existing subscriptions with a time range overlapping the start of the about to be created subscription
			subscriptions1 = db.Subscription.manager.search($user == subscription.user
				&& $catalog == subscription.catalog
				&& $startDate <= subscription.startDate
				&& $endDate >= subscription.startDate,
				false);
			// Looking for existing subscriptions with a time range overlapping the end of the about to be created subscription
			subscriptions2 = db.Subscription.manager.search($user == subscription.user && $catalog == subscription.catalog
				&& $startDate <= subscription.endDate && $endDate >= subscription.endDate,
				false);
			// Looking for existing subscriptions with a time range included in the time range of the about to be created subscription
			subscriptions3 = db.Subscription.manager.search($user == subscription.user
				&& $catalog == subscription.catalog
				&& $startDate >= subscription.startDate
				&& $endDate <= subscription.endDate,
				false);
		} else {
			// Looking for existing subscriptions with a time range overlapping the start of the about to be created subscription
			subscriptions1 = db.Subscription.manager.search($user == subscription.user
				&& $catalog == subscription.catalog
				&& $id != subscription.id
				&& $startDate <= subscription.startDate
				&& $endDate >= subscription.startDate,
				false);
			// Looking for existing subscriptions with a time range overlapping the end of the about to be created subscription
			subscriptions2 = db.Subscription.manager.search($user == subscription.user && $catalog == subscription.catalog && $id != subscription.id
				&& $startDate <= subscription.endDate && $endDate >= subscription.endDate,
				false);
			// Looking for existing subscriptions with a time range included in the time range of the about to be created subscription
			subscriptions3 = db.Subscription.manager.search($user == subscription.user
				&& $catalog == subscription.catalog
				&& $id != subscription.id
				&& $startDate >= subscription.startDate
				&& $endDate <= subscription.endDate,
				false);
		}

		if (subscriptions1.length != 0 || subscriptions2.length != 0 || subscriptions3.length != 0) {
			var subs = subscriptions1.concat(subscriptions2).concat(subscriptions3).array();
			subs = tools.ObjectListTool.deduplicate(subs);
			throw TypedError.typed('Il y a déjà une souscription pour ce membre pendant la période choisie.' + "(" + subs.join(',') + ")",
				OverlappingSubscription);
		}

		if (subscription.id != null
			&& hasPastDistribOrdersOutsideSubscription(subscription)
			&& subscription.catalog.isVariableOrdersCatalog()) {
			throw TypedError.typed('La nouvelle période sélectionnée exclue des commandes déjà passées, Il faut élargir la période sélectionnée $subName.',
				PastOrders);
		}

		if (!adminMode && hasPastDistribsWithoutOrders(subscription)) {
			throw TypedError.typed('La nouvelle période sélectionnée inclue des distributions déjà passées auxquelles le membre n\'a pas participé, Il faut choisir une date ultérieure $subName.',
				PastDistributionsWithoutOrders);
		}
	}

	/**
		Compute catalog minimum orders total.
		Can be used with catalog arg if subscription is not created yet.
	**/
	public static function getCatalogMinOrdersTotal(catalog:db.Catalog, ?subscription:db.Subscription):Float {
		if (catalog.catalogMinOrdersTotal == 0) {
			return null;
		}

		var subscriptionDistribsNb = 0;
		if (subscription != null) {
			subscriptionDistribsNb = getSubscriptionDistribsNb(subscription, null, true);
		} else {
			subscriptionDistribsNb = db.Distribution.manager.count($catalog == catalog
				&& $date >= SubscriptionService.getNewSubscriptionStartDate(catalog));
		}

		var catalogAllDistribsNb = db.Distribution.manager.count($catalog == catalog);
		if (catalogAllDistribsNb == 0)
			return null;
		var ratio = subscriptionDistribsNb / catalogAllDistribsNb;

		// safer to do a "floor" than a "round"
		var catalogMinOrdersTotal = Math.floor(ratio * catalog.catalogMinOrdersTotal);

		// si paiements, le minimum à commander correspond à la provision déja payée
		/*if ( subscription != null ) {
			var subscriptionPayments = subscription.getPaymentsTotal();
			if ( subscriptionPayments != 0 && subscriptionPayments > catalogMinOrdersTotal) {
				return subscriptionPayments;
			}
		}*/

		return catalogMinOrdersTotal;
	}

	/**
		Convert orders to a map where the key is the related distribution
	**/
	public static function ordersToOrdersByDistrib(orders:Array<db.UserOrder>):Map<db.Distribution, Array<CSAOrder>> {
		var ordersByDistrib = new Map();

		for (order in orders) {
			var o:CSAOrder = {
				quantity: order.quantity,
				productPrice: order.productPrice,
				productId: order.product.id,
				invertSharedOrder: null,
				userId2: null
			};

			var d = order.distribution;
			var existing = ordersByDistrib.get(d);
			if (existing == null) {
				ordersByDistrib.set(d, [o]);
			} else {
				existing.push(o);
				ordersByDistrib.set(d, existing);
			}
		}
		return ordersByDistrib;
	}

	/*
	 *	Checks if subscription orders meet all the catalog requirements.
	 */
	public static function areVarOrdersValid(subscription:db.Subscription):Bool {
		var catalog = subscription.catalog;

		if (catalog.distribMinOrdersTotal == 0 && catalog.catalogMinOrdersTotal == 0) {
			// nothing to check
			return true;
		}

		// get orders in correct format
		var allOrders = getSubscriptionAllOrders(subscription);
		if (allOrders.length == 0)
			throw new Error("Aucune commande dans cette souscription");
		var ordersByDistrib = ordersToOrdersByDistrib(allOrders);

		checkVarOrders(ordersByDistrib, subscription);

		return true;
	}

	/**
		Check if orders fit the catalog constraints : distribMinOrdersTotal and catalogMinOrdersTotal
		Can be used : 
		- at every order submission
		- but also when defining default order before subscribing
		- or update the default order
	**/
	public static function checkVarOrders(ordersByDistrib:Map<db.Distribution, Array<CSAOrder>>, ?subscription:db.Subscription):Bool {
		var keys = [];
		for (k in ordersByDistrib.keys())
			keys.push(k);
		if (keys.length == 0)
			throw new Error("Aucune distribution ouverte à la commande pour cette souscription");
		var catalog = keys.find(d -> d != null).catalog;

		// Minimum by distribution
		var now = Date.now().getTime();
		if (catalog.distribMinOrdersTotal > 0) {
			var distribTotal;
			for (distrib in keys) {
				// Do not check closed distribs. It allows to have non-fitting passed orders.
				// (an admin may have modified passed orders, thus making them not fitting the constraint)
				if (distrib.orderEndDate.getTime() < now)
					continue;

				distribTotal = .0;
				for (o in ordersByDistrib[distrib]) {
					distribTotal += Formatting.roundTo(o.quantity * o.productPrice, 2);
				}

				if (distribTotal < catalog.distribMinOrdersTotal) {
					var message = 'Distribution du ${Formatting.hDate(distrib.date)} : ';
					message += 'Le montant de votre commande doit être d\'au moins ${catalog.distribMinOrdersTotal} € par distribution.';
					throw TypedError.typed(message, CatalogRequirementsNotMet);
				}
			}
		}

		// Catalog minimum orders total
		var catalogMinOrdersTotal = getCatalogMinOrdersTotal(catalog, subscription);
		if (catalogMinOrdersTotal > 0) {
			// Computes orders total
			var ordersTotal = .0;
			var ordersDistribIds = [];
			for (distrib in ordersByDistrib.keys()) {
				ordersDistribIds.push(distrib.id);
				for (o in ordersByDistrib[distrib]) {
					ordersTotal += Formatting.roundTo(o.quantity * o.productPrice, 2);
				}
			}

			if (ordersTotal < catalogMinOrdersTotal) {
				var message = 'Le total de vos commandes sur la durée du contrat est de $ordersTotal € ';
				message += 'alors qu\'il doit être supérieur à $catalogMinOrdersTotal €. Vous devez commander plus pour respecter le contrat.';
				throw TypedError.typed(message, CatalogRequirementsNotMet);
			}
		}

		return true;
	}

	/**
		Find date of next unclosed distribution
	**/
	public static function getNewSubscriptionStartDate(catalog:db.Catalog):Date {
		var notClosedComingDistrib = getComingOpenDistrib(catalog);

		if (notClosedComingDistrib != null) {
			return new Date(notClosedComingDistrib.date.getFullYear(), notClosedComingDistrib.date.getMonth(), notClosedComingDistrib.date.getDate(), 0, 0, 0);
		} else {
			return null;
		}
	}

	/**
		Creates a new subscription
		@param OrdersData : defaultOrder or recurrent order
	 */
	public function createSubscription(user:db.User, catalog:db.Catalog, ?defaultOrder:Array<CSAOrder>,
			?initialOrders:Array<{id:Int, orders:Array<{productId:Int, qty:Float}>}>, ?absenceDistribIds:Array<Int>, ?absenceNb:Int, ?startDate:Date,
			?endDate:Date):db.Subscription {
		if (startDate == null)
			startDate = getNewSubscriptionStartDate(catalog);
		if (startDate == null)
			throw new Error("Aucune distribution non fermée dans le futur");
		if (endDate == null)
			endDate = catalog.endDate;

		// if the user is not a member of the group
		if (!user.isMemberOf(catalog.group)) {
			if (catalog.group.regOption == RegOption.Open) {
				user.makeMemberOf(catalog.group);
			} else {
				throw new Error(user.getName() + " n'est pas membre de " + catalog.group.name);
			}
		}

		var subscription = new db.Subscription();
		subscription.user = user;
		subscription.catalog = catalog;
		subscription.splitPayments = true;
		subscription.startDate = new Date(startDate.getFullYear(), startDate.getMonth(), startDate.getDate(), 0, 0, 0);
		subscription.endDate = new Date(endDate.getFullYear(), endDate.getMonth(), endDate.getDate(), 23, 59, 59);

		// is there a secondary user in this subscription
		if (catalog.type == db.Catalog.TYPE_CONSTORDERS) {
			var user2 = checkUser2(defaultOrder);
			subscription.user2 = db.User.manager.get(user2, false);
		}

		if (absenceDistribIds != null) {
			// absences are defined
			AbsencesService.setAbsences(subscription, absenceDistribIds, false);
		} else {
			// only absence number is defined, thus we get absence dates automatically
			var nb = absenceNb != null ? absenceNb : 0;
			AbsencesService.setAbsences(subscription, AbsencesService.getAutomaticAbsentDistribs(catalog, nb).map(d -> d.id), false);
		}

		checkSubscriptionBeforeUpdate(subscription);
		subscription.insert();

		if (catalog.hasDefaultOrdersManagement()) {
			// default orders is used only in constant orders, or variable orders with distribMinOrdersTotal
			this.setDefaultOrders(subscription, defaultOrder);
		}
		if (initialOrders != null) {
			// initial orders is used by var contracts with minimum over the whole contract duration
			this.setOrders(subscription, initialOrders);
		}

		SubscriptionService.createOrUpdateTotalOperation(subscription);
		SubscriptionService.areVarOrdersValid(subscription);

		// Email notification
		sendSubscriptionCreatedEmails(subscription);
		PaymentService.updateUserBalance(user, catalog.group);
		return subscription;
	}

	function sendSubscriptionCreatedEmails(subscription:db.Subscription) {
		var catalog = subscription.catalog;
		// one share per member if they alternate the baskets
		var shares = subscription.getShares();
		var defaultOrder = subscription.getDefaultOrders().map(o -> return {
			quantity: o.quantity,
			product: db.Product.manager.get(o.productId, false)
		}).filter(o -> o.quantity > 0);
		var abss = subscription.getAbsentDistribs();
		var absentDistribs = abss.length > 0 ? abss.map(d -> return Formatting.dDate(d.date)).join(", ") : null;
		var getUserHtml = (isSecondMember:Bool) -> App.current.processTemplate("mail/notifications/subscription-created-user.mtt", {
			isSecondMember: isSecondMember,
			catalog: catalog,
			vendor: catalog.vendor,
			subscription: subscription,
			shares: shares,
			engagement: SubscriptionService.getSubscriptionConstraints(subscription),
			nbDistributions: SubscriptionService.getSubscriptionDistribsNb(subscription),
			nextDistrib: Formatting.dDate(SubscriptionService.getSubscriptionDistributions(subscription)[0].date),
			isConst: catalog.isConstantOrdersCatalog(),
			isVarWithDefault: catalog.isVariableOrdersCatalog() && catalog.hasDefaultOrdersManagement(),
			isVarWithMin: catalog.isVariableOrdersCatalog() && catalog.catalogMinOrdersTotal > 0,
			defaultOrder: defaultOrder,
			hasAbsencesManagement: catalog.hasAbsencesManagement(),
			absentDistribs: absentDistribs,
		});

		if (catalog.isConstantOrdersCatalog()
			|| catalog.hasDefaultOrdersManagement()
			|| catalog.catalogMinOrdersTotal > 0
			|| defaultOrder.length > 0) {
			for (share in shares) {
				var html = getUserHtml(share.user.id != subscription.user.id);
				db.NotificationMail.createNotification(html, html, db.NotificationMail.HOURLY, db.NotificationMail.makeSubject(subscription),
					catalog.group, share.user, []);
			}
		}

		// if the first distribution is past, and the subscription has constraints, notify the coordinator
		if (catalog.getDistribs(false).find(d -> d.date.getTime() < Date.now().getTime()) != null
			&& (catalog.isConstantOrdersCatalog() || catalog.hasDefaultOrdersManagement() || catalog.catalogMinOrdersTotal > 0)) {
			var html = App.current.processTemplate("mail/notifications/subscription-created-coordinator.mtt", {
				catalog: catalog,
				vendor: catalog.vendor,
				subscription: subscription,
				shares: shares,
				defaultOrder: defaultOrder,
				engagement: SubscriptionService.getSubscriptionConstraints(subscription),
				nbDistributions: SubscriptionService.getSubscriptionDistribsNb(subscription),
				nextDistrib: Formatting.dDate(SubscriptionService.getSubscriptionDistributions(subscription)[0].date),
				isConst: catalog.isConstantOrdersCatalog(),
				isVarWithDefault: catalog.isVariableOrdersCatalog() && catalog.hasDefaultOrdersManagement(),
				isVarWithMin: catalog.isVariableOrdersCatalog() && catalog.catalogMinOrdersTotal > 0,
				hasAbsencesManagement: catalog.hasAbsencesManagement(),
				absentDistribs: absentDistribs,
			});

			db.NotificationMail.createNotification(html, html, db.NotificationMail.COORDINATOR_HOURLY, db.NotificationMail.makeSubject(subscription),
				catalog.group, catalog.contact, []);
		}
	}

	public static function checkUser2(ordersData:Array<CSAOrder>):Int {
		// check that there is only one secondary user
		var user2 = null;
		for (order in ordersData) {
			if (order.userId2 != null) {
				if (user2 == null) {
					user2 = order.userId2;
				} else if (user2 != order.userId2) {
					throw new Error("Il n'est pas possible d'alterner vos paniers avec plusieurs personnes. Choisissez un seul binôme.");
				}
			}
		}
		return user2;
	}

	/**
		Update an existing subscription.
		Optionnaly updates recurrent order(CONST) or default order(VAR) with ordersData param
	**/
	public function updateSubscription(subscription:db.Subscription, startDate:Date, endDate:Date, ?ordersData:Array<CSAOrder>) {
		if (startDate == null || endDate == null) {
			throw new Error('La date de début et de fin de la souscription doivent être définies.');
		}

		subscription.lock();

		var previousStartDate = subscription.startDate;

		subscription.startDate = new Date(startDate.getFullYear(), startDate.getMonth(), startDate.getDate(), 0, 0, 0);
		subscription.endDate = new Date(endDate.getFullYear(), endDate.getMonth(), endDate.getDate(), 23, 59, 59);

		// check secondary user for CONSTORDERS
		if (subscription.catalog.isConstantOrdersCatalog() && ordersData != null) {
			var userId2 = checkUser2(ordersData);
			if (userId2 != null) {
				subscription.user2 = db.User.manager.get(userId2, false);
			}
		}

		checkSubscriptionBeforeUpdate(subscription, previousStartDate);

		subscription.update();

		if (subscription.catalog.hasDefaultOrdersManagement() && ordersData != null) {
			updateDefaultOrders(subscription, ordersData);
		}
	}

	public static function getOperations(subscription:db.Subscription, ?lock = false):Array<db.Operation> {
		return db.Operation.manager.search($subscription == subscription, {orderBy: -date}, lock).array();
	}

	/**
	 *  Deletes a subscription if there is no orders that occurred in the past
	 */
	public static function deleteSubscription(subscription:db.Subscription) {
		subscription.lock();

		if (hasPastDistribOrders(subscription)) {
			throw TypedError.typed('Impossible de supprimer cette souscription car il y a des distributions passées avec des commandes.', PastOrders);
		}

		// cant delete if some payment has been recorded
		if (db.Operation.manager.count($subscription == subscription && $type == Payment) > 0) {
			throw new Error('Impossible de supprimer cette souscription car il y a des paiements enregistrés.');
		}

		// Delete all the orders for this subscription
		var subscriptionOrders = db.UserOrder.manager.search($subscription == subscription, false);
		for (order in subscriptionOrders) {
			OrderService.delete(order, true);
		}

		// Delete all the operations for this subscription
		var members = [subscription.user];
		for (operation in getOperations(subscription, true)) {
			var member = operation.user;
			if (!members.exists(m -> m.id == member.id))
				members.push(member);
			operation.delete();
		}

		for (member in members)
			service.PaymentService.updateUserBalance(member, subscription.catalog.group);
		subscription.delete();
	}

	/**
	 *  Checks whether there are orders with non zero quantity in the past
	 */
	public static function hasPastDistribOrders(subscription:db.Subscription):Bool {
		if (!hasPastDistributions(subscription)) {
			return false;
		} else {
			var pastDistributions = getSubscriptionDistributions(subscription, 'past');
			for (distribution in pastDistributions) {
				if (db.UserOrder.manager.count($distribution == distribution && $subscription == subscription && $quantity > 0) > 0) {
					return true;
				}
			}
		}
		return false;
	}

	public static function hasPastDistribOrdersOutsideSubscription(subscription:db.Subscription):Bool {
		var now = Date.now();
		var endOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 23, 59, 59);
		var orders = db.UserOrder.manager.search($subscription == subscription, false).array();
		for (order in orders) {
			if (order.distribution != null) {
				if (order.distribution.date.getTime() <= endOfToday.getTime()
					&& (order.distribution.date.getTime() < subscription.startDate.getTime()
						|| order.distribution.date.getTime() > subscription.endDate.getTime())) {
					return true;
				}
			}
		}

		return false;
	}

	public static function hasPastDistribsWithoutOrders(subscription:db.Subscription):Bool {
		if (!hasPastDistributions(subscription)) {
			return false;
		} else
			if (/*( subscription.catalog.type == db.Catalog.TYPE_VARORDER && subscription.catalog.requiresOrdering ) ||*/ subscription.catalog.type == db.Catalog.TYPE_CONSTORDERS) {
			// fbarbut 2021-01-13 : on ne veut pas bloquer les commandes si le contrat est variable avec commande obligatoires, et qu'il y a des distributions sans commandes.
			var pastDistributions = getSubscriptionDistributions(subscription, 'past');
			for (distribution in pastDistributions) {
				if (db.UserOrder.manager.count($distribution == distribution && $subscription == subscription) == 0) {
					return true;
				}
			}
		}
		return false;
	}

	public static function hasPastDistributions(subscription:db.Subscription):Bool {
		return getSubscriptionDistribsNb(subscription, 'past') != 0;
	}

	/**
		When a distribution was merged into another one, its orders may have kept their own turn :
		for each distribution and product, which baskets differ from the default order.
	**/
	static function getMergedOrdersTurns(subscription:db.Subscription, orders:Array<db.UserOrder>):Map<String, Array<Bool>> {
		var turns = new Map<String, Array<Bool>>();
		var defaultOrders = subscription.getDefaultOrders();
		orders = orders.filter(o -> o.user2 != null && o.distribution != null && o.distribution.quantities > 1);
		orders.sort((a, b) -> a.id - b.id);
		for (order in orders) {
			var defaultOrder = defaultOrders.find(o -> o.productId == order.product.id);
			var isInvertedByDefault = defaultOrder != null && defaultOrder.invertSharedOrder == true;
			var key = order.distribution.id + "-" + order.product.id;
			if (!turns.exists(key))
				turns.set(key, []);
			// the baskets of a same member are in a single order
			var basketsNb = defaultOrder != null && defaultOrder.quantity > 0 ? Math.round(order.quantity / defaultOrder.quantity) : 1;
			for (i in 0...basketsNb)
				turns.get(key).push(order.hasInvertSharedOrder() != isInvertedByDefault);
		}
		return turns;
	}

	/**
		When a distribution was merged into another one, a member who was absent from one of them has fewer baskets than the others :
		current number of baskets of this subscription, by merged distribution.
	**/
	static function getMergedBasketsNb(subscription:db.Subscription, orders:Array<db.UserOrder>):Map<Int, Int> {
		var basketsNb = new Map<Int, Int>();
		for (defaultOrder in subscription.getDefaultOrders()) {
			if (!(defaultOrder.quantity > 0))
				continue;
			var quantities = new Map<Int, Float>();
			for (order in orders) {
				if (order.distribution == null || order.distribution.quantities < 2 || order.product.id != defaultOrder.productId || !(order.quantity > 0))
					continue;
				var id = order.distribution.id;
				quantities.set(id, (quantities.exists(id) ? quantities.get(id) : 0) + order.quantity);
			}
			for (id in quantities.keys()) {
				var nb = Std.int(Math.max(1, Math.round(quantities.get(id) / defaultOrder.quantity)));
				if (!basketsNb.exists(id) || basketsNb.get(id) < nb)
					basketsNb.set(id, nb);
			}
		}
		return basketsNb;
	}

	/**
		(re)create contract's recurrent orders.
		If contract is CONST : recreate all orders, not possible if there is orders in the past
		if contract is VAR : recreate all orders of future open distribs. 
		@param formerAbsentDistribIds absences before they were changed
	**/
	public function createRecurrentOrders(subscription:db.Subscription, ordersData:Array<CSAOrder>, ?formerAbsentDistribIds:Array<Int>):Array<db.UserOrder> {
		var catalog = subscription.catalog;
		if (ordersData == null) {
			ordersData = subscription.getDefaultOrders();
		}

		// delete existing userOrders
		var subscriptionAllOrders = getSubscriptionAllOrders(subscription);
		var keptTurns = getMergedOrdersTurns(subscription, subscriptionAllOrders.array());
		var mergedBasketsNb = getMergedBasketsNb(subscription, subscriptionAllOrders.array());
		var now = Date.now().getTime();
		for (order in subscriptionAllOrders) {
			if (catalog.isVariableOrdersCatalog() && order.distribution.orderEndDate.getTime() < now) {
				// if catalog is variable and distrib is closed, do not delete order
				// if order was moved from another shifted distribution, do not delete
				continue;
			}

			OrderService.delete(order, true);
		}

		// recreate orders
		var t = sugoi.i18n.Locale.texts;
		var orders:Array<db.UserOrder> = [];
		var absentDistribIds = catalog.hasAbsencesManagement() ? subscription.getAbsentDistribIds() : [];
		if (formerAbsentDistribIds == null)
			formerAbsentDistribIds = absentDistribIds;
		for (distribution in getSubscriptionDistributions(subscription, "allIncludingAbsences")) {
			if (catalog.isVariableOrdersCatalog() && distribution.orderEndDate.getTime() < now) {
				// if catalog is variable and distrib is closed, do not recreate order
				continue;
			}

			// distributions can have multiple quantities in case another distribution was merged into this one
			var absencesNb = absentDistribIds.count(id -> id == distribution.id);
			var basketsNb = distribution.quantities - absencesNb;
			if (absencesNb > 0 && absencesNb == formerAbsentDistribIds.count(id -> id == distribution.id)) {
				// same absences : a basket that was cancelled when it was shifted to this date does not come back
				var currentNb = mergedBasketsNb.exists(distribution.id) ? mergedBasketsNb.get(distribution.id) : 0;
				if (currentNb < basketsNb)
					basketsNb = currentNb;
			}
			if (basketsNb <= 0)
				continue;

			for (order in ordersData) {
				if (order.quantity > 0) {
					var product = db.Product.manager.get(order.productId, false);
					// User2 + Invert
					var user2:db.User = null;
					var invert = false;
					if (order.userId2 != null && order.userId2 != 0) {
						user2 = db.User.manager.get(order.userId2, false);
						if (user2 == null)
							throw new Error('Impossible de trouver l\'utilisateur #${order.userId2}');
						if (subscription.user.id == user2.id)
							throw new Error("Les deux comptes sélectionnés doivent être différents");
						if (!user2.isMemberOf(product.catalog.group))
							throw new Error('L\'utilisateur #${user2} ne fait pas partie de ce groupe');

						invert = order.invertSharedOrder;
					}
					var newOrder = null;
					try {
						for (i in 0...basketsNb) {
							var turns = keptTurns.get(distribution.id + "-" + order.productId);
							var invertThis = (invert == true) != (turns != null && turns[i] == true);
							newOrder = OrderService.make(subscription.user, order.quantity, product, distribution.id, false, subscription, user2, invertThis);
							if (newOrder != null)
								orders.push(newOrder);
						}
					} catch (e:tink.core.Error) {
						// throw new Error(e.message);
						throw TypedError.typed(e.message, CatalogRequirementsNotMet);
					}
				}
			}
		}

		App.current.event(MakeOrder(orders));

		createOrUpdateTotalOperation(subscription);

		return orders;
	}

	/**
		Update default orders (store it in the subscription entity) and create the recurrent UserOrders
		DefaultOrders can be on a variable contract 
		Or can be the recurring order of a constant CSA contrat
	**/
	public function updateDefaultOrders(subscription:db.Subscription, defaultOrders:Array<CSAOrder>) {
		if (subscription == null)
			throw new Error('La souscription n\'existe pas');

		defaultOrders = defaultOrders.filter(o -> o.quantity > 0);

		subscription.lock();

		// si contrat variable et commandes non ouvertes,
		// => si commande mini > 0 et commande par défaut nulle ou = 0 ou si non admin
		if (subscription.catalog.isVariableOrdersCatalog() && !subscription.catalog.hasOpenOrders()) {
			if ((subscription.catalog.distribMinOrdersTotal > 0 && (defaultOrders == null || defaultOrders.length == 0)) || !adminMode) {
				throw new Error('La commande par défaut ne peut pas être vide ou vous n\'avez pas les droits nécessaire à sa modification. (Souscription de ${subscription.user.getName()})');
			}
		}

		// if constantOrders, the user (not admin) can edit default orders only while orders are open
		// and the order end date of the first distribution of the subscription is not passed
		if (subscription.catalog.isConstantOrdersCatalog() && !adminMode) {
			if (!canMemberEditConstOrders(subscription)) {
				throw TypedError.typed('La modification de votre commande n\'est plus possible : les commandes en ligne sont fermées ou la date de fermeture des commandes de la première distribution de votre souscription est passée. Veuillez contacter le coordinateur du contrat.',
					SubscriptionServiceError.PastOrders);
			}
			if (hasPastDistribOrders(subscription)) {
				throw TypedError.typed('Il y a des commandes pour des distributions passées. Les commandes du passé ne pouvant être modifiées, il faut recréer une nouvelle souscription avec une nouvelle commande.',
					SubscriptionServiceError.PastOrders);
			}
		}

		setDefaultOrders(subscription, defaultOrders);

		// check if default Orders meet the catalog requirements
		if (subscription.catalog.isVariableOrdersCatalog()) {
			areVarOrdersValid(subscription);
		}
	}

	/**
		A member (not admin) can edit the recurring order of a constant orders subscription
		while the members can order online and the order end date
		of the first distribution of the subscription is not passed.
	**/
	public static function canMemberEditConstOrders(subscription:db.Subscription):Bool {
		if (subscription == null || !subscription.catalog.isConstantOrdersCatalog()) {
			return false;
		}
		if (!subscription.catalog.hasOpenOrders()) {
			return false;
		}

		var firstDistribution:db.Distribution = getSubscriptionDistributions(subscription, "allIncludingAbsences")[0];
		if (firstDistribution == null) {
			return false;
		}
		return firstDistribution.orderEndDate.getTime() > Date.now().getTime();
	}

	function setDefaultOrders(subscription:db.Subscription, defaultOrders:Array<CSAOrder>) {
		try {
			createRecurrentOrders(subscription, defaultOrders);
		} catch (e:tink.core.Error) {
			throw TypedError.typed(e.message, CatalogRequirementsNotMet);
		}
		subscription.defaultOrders = haxe.Json.stringify(defaultOrders);
		subscription.update();
	}

	public function updateOrders(subscription:db.Subscription, orders:Array<{id:Int, orders:Array<{productId:Int, qty:Float}>}>) {
		setOrders(subscription, orders);

		SubscriptionService.createOrUpdateTotalOperation(subscription);
		SubscriptionService.areVarOrdersValid(subscription);
	}

	/**
		Check orders sent by a user : distributions and products must belong to the catalog.
		Only managers can change the orders of a distribution whose orders are closed.
		Distributions not yet open are allowed : a member can copy an order to the next distributions.
	**/
	public static function checkOrders(catalog:db.Catalog, orders:Array<{id:Int, orders:Array<{productId:Int, qty:Float}>}>, isManager:Bool):Void {
		if (orders == null) return;
		var now = Date.now().getTime();

		for (d in orders) {
			var distribution = db.Distribution.manager.get(d.id, false);
			if (distribution == null || distribution.catalog.id != catalog.id) {
				throw new Error(403, "Cette distribution ne fait pas partie du contrat.");
			}
			if (d.orders.length == 0) continue;
			if (!isManager && distribution.orderEndDate != null && distribution.orderEndDate.getTime() <= now) {
				throw new Error(403, 'Les commandes sont fermées pour la distribution du ${Formatting.dDate(distribution.date)}.');
			}
			for (order in d.orders) {
				var product = db.Product.manager.get(order.productId, false);
				if (product == null || product.catalog.id != catalog.id) {
					throw new Error(403, "Ce produit ne fait pas partie du contrat.");
				}
			}
		}
	}

	function setOrders(sub:db.Subscription, orders:Array<{id:Int, orders:Array<{productId:Int, qty:Float}>}>) {
		for (d in orders) {
			for (order in d.orders) {
				var p = db.Product.manager.get(order.productId, false);

				var prevOrder = db.UserOrder.manager.select($product == p && $user == sub.user && $distributionId == d.id, true);
				if (prevOrder == null) {
					try {
						OrderService.make(sub.user, order.qty, p, d.id, null, sub);
					} catch (e:tink.core.Error) {
						// var msg = e.message;
						// App.current.session.addMessage(msg, true);
						throw new Error(e.message);
						// throw e;
					}
				} else {
					if (p.multiWeight) {
						try {
							OrderService.editMultiWeight(prevOrder, order.qty);
						} catch (e:tink.core.Error) {
							throw new Error(e.message);
							// throw e;
						}
					} else {
						try {
							OrderService.edit(prevOrder, order.qty);
						} catch (e:tink.core.Error) {
							// var msg = e.message;
							// App.current.session.addMessage(msg, true);
							throw new Error(e.message);
							// throw e;
						}
					}
				}
			}
		}
	}

	/**
		Create or update the operations holding the total of the orders, then the balance of the members.
		There is one operation, for the holder, unless the members of the subscription share the payments.
		Returns the operation of the holder.
	**/
	public static function createOrUpdateTotalOperation(subscription:db.Subscription):db.Operation {
		if (subscription == null)
			throw new Error('Pas de souscription fournie.');

		var operations = db.Operation.manager.search($subscription == subscription && $type == SubscriptionTotal, true).array();
		var shares = subscription.getShares();
		var holderId = subscription.user.id;

		var holderOperation:db.Operation = null;
		for (share in shares) {
			// a member without any order owes nothing, their former operation is removed below
			if (share.user.id != holderId && share.ordersTotal == 0)
				continue;
			var operation = saveTotalOperation(subscription, share.user, operations.find(o -> o.user.id == share.user.id), share.ordersTotal);
			if (share.user.id == holderId)
				holderOperation = operation;
		}

		if (subscription.splitPayments) {
			for (operation in operations) {
				var member = operation.user;
				if (member.id == holderId || shares.exists(share -> share.user.id == member.id && share.ordersTotal != 0))
					continue;
				operation.delete();
				service.PaymentService.updateUserBalance(member, subscription.catalog.group);
			}
		}

		return holderOperation;
	}

	static function saveTotalOperation(subscription:db.Subscription, member:db.User, totalOperation:Null<db.Operation>, ordersTotal:Float):db.Operation {
		if (totalOperation == null) {
			totalOperation = new db.Operation();
			totalOperation.name = "Total Commandes";
			totalOperation.type = SubscriptionTotal;
			totalOperation.user = member;
			totalOperation.subscription = subscription;
			totalOperation.group = subscription.catalog.group;
			totalOperation.pending = false;
		}

		// create or update it if needed
		if (totalOperation.id == null || totalOperation.amount != (0 - ordersTotal)) {
			totalOperation.date = Date.now();
			totalOperation.amount = 0 - ordersTotal;

			if (totalOperation.id != null) {
				totalOperation.update();
			} else {
				totalOperation.insert();
			}

			service.PaymentService.updateUserBalance(totalOperation.user, totalOperation.group);
		}

		return totalOperation;
	}

	/**
		Update the total operation (and the member balance) of the subscriptions of these orders.
		To call after changing the quantity or the price of existing orders.
	**/
	public static function updateTotalOperations(orders:Array<db.UserOrder>):Void {
		var updatedSubscriptionIds = new Array<Int>();
		for (order in orders) {
			var subscription = order.subscription;
			if (subscription == null || updatedSubscriptionIds.has(subscription.id))
				continue;
			updatedSubscriptionIds.push(subscription.id);
			createOrUpdateTotalOperation(subscription);
		}
	}

	// public static function updateCatalogSubscriptionsOperation( catalog : db.Catalog ) {
	// 	for ( subscription in SubscriptionService.getCatalogSubscriptions(catalog) ) {
	// 		createOrUpdateTotalOperation( subscription );
	// 	}
	// }

	/**
		Transfer the balance of a member to another subscription that they pay
	**/
	public static function transferBalance(fromSubscription:db.Subscription, toSubscription:db.Subscription, member:db.User) {
		if (fromSubscription == null || toSubscription == null)
			throw new Error('Pas de souscriptions fournies.');
		var share = fromSubscription.getMemberShare(member);
		if (share == null || toSubscription.getMemberShare(member) == null)
			throw new Error('Le transfert est possible uniquement pour un même membre.');
		var balance = share.balance;
		/** Permettre de transférer une souscription négative **/
		/*
			if( balance <= 0 ) throw new Error( 'Impossible de transférer un solde négatif ou à zéro.' );
		 */
		var operationFrom = new db.Operation();
		operationFrom.name = "Transfert du solde sur la souscription #" + toSubscription.id + " de " + toSubscription.catalog.name;
		operationFrom.type = Payment;
		operationFrom.setPaymentData({type: 'transfer'});
		operationFrom.user = member;
		operationFrom.subscription = fromSubscription;
		operationFrom.group = fromSubscription.catalog.group;
		operationFrom.pending = false;
		operationFrom.date = Date.now();
		operationFrom.amount = 0 - balance;

		var operationTo = new db.Operation();
		operationTo.name = "Transfert du solde de la souscription #" + fromSubscription.id + " de " + fromSubscription.catalog.name;
		operationTo.type = Payment;
		operationTo.setPaymentData({type: 'transfer'});
		operationTo.user = member;
		operationTo.subscription = toSubscription;
		operationTo.group = toSubscription.catalog.group;
		operationTo.pending = false;
		operationTo.date = Date.now();
		operationTo.amount = balance;

		operationFrom.insert();
		operationTo.insert();

		service.PaymentService.updateUserBalance(member, fromSubscription.catalog.group);
		if (fromSubscription.catalog.group.id != toSubscription.catalog.group.id) {
			service.PaymentService.updateUserBalance(member, toSubscription.catalog.group);
		}
	}
	/*public static function getDistribOrdersAverageTotal( subscription : db.Subscription ) : Float {

		if( subscription == null || subscription.id == null )  throw new Error( 'Pas de souscription fournie.' );
		var distribsOrderedNb = sys.db.Manager.cnx.request('SELECT COUNT(DISTINCT distributionId) FROM UserOrder WHERE subscriptionId=${subscription.id}').getIntResult(0);
		if( distribsOrderedNb == 0 ) return 0;
		return subscription.getTotalPrice() / distribsOrderedNb;
	}*/
}
