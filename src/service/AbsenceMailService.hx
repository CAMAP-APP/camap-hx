package service;

import db.Subscription;

using Lambda;
using StringTools;

typedef CancelledBasket = {subscription:db.Subscription, member:db.User};

/**
	Tells the members who are absent on the new date of a distribution that their postponed basket is cancelled.
**/
class AbsenceMailService {
	/**
		Sends a mail to both members of the subscription.
		Returns the members to tell, and whether the mail could be sent.
	**/
	public static function notify(basket:CancelledBasket, oldDate:Date, newDate:Date):Array<{member:db.User, isSent:Bool}> {
		var subscription = basket.subscription;
		var members = subscription.user2 == null ? [subscription.user] : [subscription.user, subscription.user2];
		var shares = subscription.getShares();
		var subject = '${subscription.catalog.name} : panier du ${Formatting.dDate(oldDate)} annulé';
		return members.map(function(member) {
			var text = getText(basket, member, shares.find(s -> s.user.id == member.id), oldDate, newDate);
			return {member: member, isSent: TurnMailService.send(subscription.catalog, member, subject, text)};
		});
	}

	static function getText(basket:CancelledBasket, member:db.User, share:Null<SubscriptionShare>, oldDate:Date, newDate:Date):String {
		var catalog = basket.subscription.catalog;
		var owner = basket.member.id == member.id ? "votre panier" : 'le panier de ${basket.member.getName().htmlEscape()}';
		var text = '<p>Bonjour ${member.getName().htmlEscape()},</p>';
		text += '<p>La distribution du contrat « ${catalog.name.htmlEscape()} » (${catalog.vendor.name.htmlEscape()}) prévue le ${Formatting.hDate(oldDate)} est reportée au ${Formatting.hDate(newDate)}.</p>';
		text += '<p>Une absence est enregistrée à cette nouvelle date : <b>$owner du ${Formatting.dDate(oldDate)} est annulé</b> et n\'est plus à payer.</p>';
		if (share != null)
			text += '<p>Le total de vos commandes sur ce contrat est maintenant de ${TurnMailService.formatAmount(share.ordersTotal)}, dont ${TurnMailService.formatAmount(share.paymentsTotal)} déjà payés.</p>';
		return text + TurnMailService.getContactText(catalog);
	}
}
