package service;

import db.Subscription;
import sugoi.mail.Mail;

using Lambda;
using StringTools;

typedef Basket = {orderId:Int, date:Date, member:db.User};

/**
	Tells the members of the alternating subscriptions that their turns have changed, after a distribution was postponed.
**/
class TurnMailService {
	/**
		Who gets each basket of a subscription, by date
		@param turns see TurnService.getTurns()
	**/
	public static function getBaskets(subscription:db.Subscription, turns:Map<Int, Bool>):Array<Basket> {
		var orders = db.UserOrder.manager.search($subscription == subscription, false).array();
		var baskets = [for (order in orders)
			if (order.quantity > 0 && order.user2 != null && order.distribution != null) {
				orderId: order.id,
				date: order.distribution.date,
				member: turns.get(order.distribution.id) != order.hasInvertSharedOrder() ? order.user2 : order.user
			}
		];
		baskets.sort((a, b) -> Reflect.compare(a.date.getTime(), b.date.getTime()));
		return baskets;
	}

	/**
		Sends a mail to both members if the turn of a basket to come has changed.
		Returns the members to tell, and whether the mail could be sent.
	**/
	public static function notify(subscription:db.Subscription, before:Array<Basket>, after:Array<Basket>, oldDate:Date,
			newDate:Date):Array<{member:db.User, isSent:Bool}> {
		var now = Date.now().getTime();
		var upcoming = after.filter(basket -> basket.date.getTime() > now);
		var hasChanged = upcoming.exists(basket -> before.exists(b -> b.orderId == basket.orderId && b.member.id != basket.member.id));
		if (!hasChanged)
			return [];

		var shares = subscription.getShares();
		return [
			{member: subscription.user, mate: subscription.user2},
			{member: subscription.user2, mate: subscription.user}
		].map(function(pair) {
			var share = subscription.splitPayments ? shares.find(s -> s.user.id == pair.member.id) : null;
			var text = getText(subscription.catalog, pair.member, pair.mate, upcoming, share, oldDate, newDate);
			return {member: pair.member, isSent: send(subscription.catalog, pair.member, '${subscription.catalog.name} : vos tours de panier ont changé', text)};
		});
	}

	static function getText(catalog:db.Catalog, member:db.User, mate:db.User, upcoming:Array<Basket>, share:Null<SubscriptionShare>, oldDate:Date,
			newDate:Date):String {
		var mateName = mate.getName().htmlEscape();
		var text = '<p>Bonjour ${member.getName().htmlEscape()},</p>';
		text += '<p>La distribution du contrat « ${catalog.name.htmlEscape()} » (${catalog.vendor.name.htmlEscape()}) prévue le ${Formatting.hDate(oldDate)} est reportée au ${Formatting.hDate(newDate)}.</p>';
		text += '<p>Vous alternez vos paniers avec $mateName : <b>vos tours ont changé</b>. Voici les prochaines dates.</p>';
		text += '<p><b>Vos paniers :</b></p>' + getList(upcoming, member);
		text += '<p><b>Paniers de $mateName :</b></p>' + getList(upcoming, mate);
		if (share != null)
			text += '<p>Le total de vos paniers sur ce contrat est maintenant de ${formatAmount(share.ordersTotal)}, dont ${formatAmount(share.paymentsTotal)} déjà payés.</p>';
		return text + getContactText(catalog);
	}

	public static function getContactText(catalog:db.Catalog):String {
		if (catalog.contact == null)
			return "";
		return '<p>Une question ? Contactez ${catalog.contact.getName().htmlEscape()} : ${catalog.contact.email.htmlEscape()}</p>';
	}

	static function getList(baskets:Array<Basket>, member:db.User):String {
		var dates = new Array<String>();
		for (basket in baskets) {
			var date = Formatting.hDate(basket.date);
			if (basket.member.id == member.id && !dates.has(date))
				dates.push(date);
		}
		return dates.length == 0 ? "<p>Aucun</p>" : "<ul>" + dates.map(date -> '<li>$date</li>').join("") + "</ul>";
	}

	public static function formatAmount(amount:Float):String {
		return Std.string(Formatting.roundTo(amount, 2)).replace(".", ",") + " €";
	}

	/**
		An invalid address must not prevent the distribution from being postponed.
	**/
	public static function send(catalog:db.Catalog, member:db.User, subject:String, text:String):Bool {
		if (!Mail.isValid(member.email))
			return false;
		var mail = new Mail();
		mail.addRecipient(member.email, member.getName(), member.id);
		if (Mail.isValid(member.email2))
			mail.addRecipient(member.email2);
		if (catalog.contact != null && Mail.isValid(catalog.contact.email))
			mail.setReplyTo(catalog.contact.email, catalog.contact.getName());
		mail.setSubject(subject);
		mail.setHtmlBody(App.current.processTemplate("mail/message.mtt", {text: text, group: catalog.group}));
		App.sendMail(mail, catalog.group);
		return true;
	}
}
