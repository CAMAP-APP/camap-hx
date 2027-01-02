package controller.api;

import db.UserGroup;
import haxe.Json;
import service.OrderService;
import service.SubscriptionService;
import tink.core.Error;

typedef OrdersDto = Array<{id:Int, orders:Array<{productId:Int, qty:Float}>}>;

typedef NewSubscriptionDto = {
	userId:Int,
	catalogId:Int,
	defaultOrder:Array<CSAOrder>,
	absentDistribIds:Array<Int>,
	initialOrders:OrdersDto
};

typedef UpdateOrdersDto = {
	// id is distributionId
	distributions:OrdersDto,
};

class Subscription extends Controller {
	/**
		Get or create a subscription
	**/
	public function doDefault(?sub:db.Subscription) {
		// Create a new sub
		var post = sugoi.Web.getPostData();
		if (post != null && sub == null) {
			var newSubData:NewSubscriptionDto = Json.parse(StringTools.urlDecode(post));
			var user = db.User.manager.get(newSubData.userId, false);
			var catalog = db.Catalog.manager.get(newSubData.catalogId, false);

      var isManager = isOrdersManager(catalog);
      var isSelf = app.user.id == user.id;

      if (!isManager && !isSelf) {
        throw new Error(403, "Vous ne disposez pas des droits (Gestionnaire de catalogue ou Administrateur) pour créer une souscription pour cet utilisateur");
      }

			// Ajout Amaury blocage souscriptions sauvages
			if (!catalog.hasOpenOrders() && !isManager) {
				throw new Error("Les souscriptions à ce catalogue sont fermées. Veuillez contacter le coordinateur du contrat.");
			}

			SubscriptionService.checkOrders(catalog, newSubData.initialOrders, isManager);

			var ss = new SubscriptionService();
      ss.adminMode = true;
			sub = ss.createSubscription(user, catalog, newSubData.defaultOrder, newSubData.initialOrders, newSubData.absentDistribIds);
		}

		getSubscription(sub);
	}

	/**
		update Orders of a subscription
	**/
	public function doUpdateOrders(sub:db.Subscription) {
		// Create a new sub
		var post = sugoi.Web.getPostData();
		if (post != null) {
			var updateOrdersData:UpdateOrdersDto = Json.parse(StringTools.urlDecode(post));

			if (!app.user.isAdmin() && !app.user.canManageContract(sub.catalog) && app.user.id != sub.user.id) {
				throw new Error(403, "Vous n'êtes pas autorisé à modifier la souscription de cet utilisateur.");
			}
			// Ajout Amaury blocage souscriptions sauvages
			var isManager = isOrdersManager(sub.catalog);
			if (!sub.catalog.hasOpenOrders() && !isManager) {
				throw new Error("Les souscriptions à ce catalogue sont fermées. Veuillez contacter le coordinateur du contrat.");
			}
			// the recurring order of a constant orders contract is saved by doUpdateDefaultOrder()
			if (sub.catalog.isConstantOrdersCatalog() && !isManager) {
				throw new Error(403, "Les commandes de ce contrat ne peuvent pas être modifiées par distribution.");
			}
			SubscriptionService.checkOrders(sub.catalog, updateOrdersData.distributions, isManager);

			var ss = new SubscriptionService();
      ss.adminMode = true;
			ss.updateOrders(sub, updateOrdersData.distributions);
		}

		getSubscription(sub);
	}

	public function doUpdateDefaultOrder(sub:db.Subscription) {
		// Create a new sub
		var post = sugoi.Web.getPostData();
		if (post != null) {
			var updateDefaultOrderData:Array<CSAOrder> = Json.parse(StringTools.urlDecode(post));

			if (!app.user.isAdmin() && !app.user.canManageContract(sub.catalog) && app.user.id != sub.user.id) {
				throw new Error(403, "Vous n'êtes pas autorisé à modifier la souscription de cet utilisateur.");
			}

			var ss = new SubscriptionService();
      if (isOrdersManager(sub.catalog)) {
        ss.adminMode = true;
      }
			try {
				ss.updateDefaultOrders(sub, updateDefaultOrderData);
			} catch (e:tink.core.Error) {
				// throw (e);
				throw TypedError.typed(e.message, SubscriptionServiceError.InvalidParameters);
			}
		}

		getSubscription(sub);
	}

	/**
		Check default order for constraints, before creating the subscription
	**/
	public function doCheckDefaultOrder(catalog:db.Catalog) {
		var post = sugoi.Web.getPostData();
		if (post != null) {
			var defaultOrder:Array<CSAOrder> = Json.parse(StringTools.urlDecode(post));
			var ordersByDistrib:Map<db.Distribution, Array<CSAOrder>> = null;
			if (catalog.hasStockManagement()) {
				ordersByDistrib = buildOrdersByDistrib(catalog, defaultOrder);
				OrderService.assertStocksAvailable(catalog, ordersByDistrib);
			}

			// no default order to check in those cases
			if (catalog.isConstantOrdersCatalog() || (catalog.distribMinOrdersTotal == 0 && catalog.catalogMinOrdersTotal == 0)) {
				return json({defaultOrderCheck: true});
			}

			if (ordersByDistrib == null)
				ordersByDistrib = buildOrdersByDistrib(catalog, defaultOrder);
			if (SubscriptionService.checkVarOrders(ordersByDistrib)) {
				json({defaultOrderCheck: true});
			}
		}
	}

	private function buildOrdersByDistrib(catalog:db.Catalog, defaultOrder:Array<CSAOrder>) {
		var ordersByDistrib = new Map<db.Distribution, Array<CSAOrder>>();
		var distribs = db.Distribution.manager.search($catalog == catalog
			&& $date >= SubscriptionService.getNewSubscriptionStartDate(catalog));
		var ordersByDistrib = new Map<db.Distribution, Array<CSAOrder>>();
		for (d in distribs) {
			try {
				ordersByDistrib.set(d, defaultOrder);
			} catch (e:tink.core.Error) {
				throw(e);
			}
		}
		return ordersByDistrib;
	}

	/**
		Catalog managers (super admin included) and managers of the group of the catalog
	**/
	private function isOrdersManager(catalog:db.Catalog):Bool {
		if (app.user.canManageContract(catalog)) return true;
		var userGroup = app.user.getUserGroup(catalog.group);
		return userGroup != null && userGroup.hasRight(Right.GroupAdmin);
	}

	/**
		Members of the subscription, catalog managers, group and members managers
	**/
	private function canReadSubscription(sub:db.Subscription):Bool {
		if (app.user == null) return false;
		if (app.user.id == sub.user.id) return true;
		if (sub.user2 != null && app.user.id == sub.user2.id) return true;
		if (app.user.canManageContract(sub.catalog)) return true;

		var userGroup = app.user.getUserGroup(sub.catalog.group);
		if (userGroup == null) return false;
		return userGroup.hasRight(Right.GroupAdmin) || userGroup.hasRight(Right.Membership);
	}

	private function getSubscription(sub:db.Subscription) {
		if (sub == null) {
			throw new Error(404, "Souscription introuvable.");
		}
		if (!canReadSubscription(sub)) {
			throw new Error(403, "Vous n'êtes pas autorisé à consulter cette souscription.");
		}

		var distributionsWithOrders = new Array<{id:Int, orders:Array<{id:Int, productId:Int, qty:Float}>}>();
		for (d in SubscriptionService.getSubscriptionDistributions(sub, "allIncludingAbsences")) {
			distributionsWithOrders.push({
				id: d.id,
				orders: d.getUserOrders(sub.user).array().map(o -> {
					id: o.id,
					productId: o.product.id,
					qty: o.quantity
				})
			});
		}

		// merge multiweight products on each distrib
		var distributionsWithOrders2 = [];
		for (d in distributionsWithOrders) {
			var orders:Array<{id:Int, productId:Int, qty:Float}> = [];
			for (a in d.orders) {
				if (a.qty == 0)
					continue;
				var p = db.Product.manager.get(a.productId, false);
				if (p.multiWeight) {
					var existing = orders.find(a -> a.productId == p.id);
					if (existing == null) {
						a.qty = 1;
						orders.push(a);
					} else {
						existing.qty++;
						existing.id = null;
					}
				} else {
					orders.push(a);
				}
			}
			distributionsWithOrders2.push({id: d.id, orders: orders});
		}

		var minSubscriptionOrder = SubscriptionService.getMinOrdersTotalPoportional(sub.catalog, sub);

		// the page shows the part of the user when the members share the payments
		var share = sub.getShareFor(app.user);
		// the second member can only read the subscription
		var canEdit = app.user.id == sub.user.id || isOrdersManager(sub.catalog);

		json({
			id: sub.id,
			startDate: sub.startDate,
			endDate: sub.endDate,
			user: sub.user.infos(),
			user2: sub.user2 == null ? null : sub.user2.infos(),
			catalogId: sub.catalog.id,
			constraints: SubscriptionService.getSubscriptionConstraints(sub),
			totalOrdered: share.ordersTotal,
			balance: share.balance,
			shareOwner: sub.splitPayments && sub.user2 != null ? {firstName: share.user.firstName, lastName: share.user.lastName} : null,
			distributions: distributionsWithOrders2,
			absentDistribIds: sub.getAbsentDistribIds(),
			partlyAbsentDistribIds: sub.getPartlyAbsentDistribIds(),
			defaultOrder: sub.getDefaultOrders(),
			minSubscriptionOrder: minSubscriptionOrder,
			canEdit: canEdit,
			canMemberEditConstOrders: canEdit && SubscriptionService.canMemberEditConstOrders(sub)
		});
	}
}
