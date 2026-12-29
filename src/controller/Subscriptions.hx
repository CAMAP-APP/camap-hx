package controller;

import sugoi.form.Form;
import sugoi.form.elements.Html;
import service.PaymentService;
import sugoi.Web;
import payment.Check;
import sugoi.db.Cache;
import db.Catalog;
import db.Operation.OperationType;
import service.SubscriptionService;

/**
 * Member subscription controller
 */
class Subscriptions extends controller.Controller
{

    /**
	 * Create or update my CSA subscription 
	 * @param subscription to choose between my own subscription and one where I am the second member
	 */
	 @tpl("contract/order.mtt")
     function doContract( catalog : db.Catalog, ?subscription : db.Subscription ) {
         view.catalog = catalog;
         view.userId = app.user.id;
		 view.forceTitleMobile = catalog.name;
 
         var isMine = subscription != null && subscription.catalog.id == catalog.id
             && (subscription.user.id == app.user.id || (subscription.user2 != null && subscription.user2.id == app.user.id));
         var sub = isMine ? subscription : SubscriptionService.getCurrentOrComingSubscription(app.user,catalog);
         view.subscriptionId = sub==null ? null : sub.id;
     }

    /**
		the user deletes his subscription
	**/
	function doDelete(subscription:db.Subscription){
		if( subscription.user.id!=app.user.id ) throw Error( '/', t._('Access forbidden') );
		var url = '/subscriptions/contract/${subscription.catalog.id}';
		try {
			SubscriptionService.deleteSubscription( subscription );
		} catch( error : tink.core.Error ) {
			throw Error( url , error.message );
		}
		throw Ok( url , 'La souscription a bien été supprimée.' );		
	}


	@admin
	@tpl('form.mtt')
	function doReattribute(sub:db.Subscription){

		if(sub.user.email!="deleted@camap.tld" && !App.config.DEBUG){
			throw "cette fonction marche uniquement pour l'utilisateur effacé";
		}

		var form = new sugoi.form.Form("reattribute");
		form.addElement( new sugoi.form.elements.IntSelect("user", "Membre" , sub.catalog.group.getMembersFormElementData(), null, true) );	

		if(form.isValid()){

			//update sub
			sub.lock();
			var previousUser = sub.user;
			sub.user = db.User.manager.get(form.getValueOf("user"));
			sub.update();

			//update orders
			var orders = db.UserOrder.manager.search($subscription==sub,true);
			for(o in orders){
				o.user = sub.user;
				o.update();

				//update basket
				if(o.basket.user.id != sub.user.id){
					o.basket.lock();
					o.basket.user = sub.user;
					o.basket.update();
				}
			}

			//update ops
			for ( op in SubscriptionService.getOperations(sub,true)){
				// the other member keeps the operations of their share
				if (sub.splitPayments && op.user.id != previousUser.id) continue;
				op.user = sub.user;
				op.update();
			}
			// updateUserBalance() would add the previous user to the group
			if (previousUser.isMemberOf(sub.catalog.group))
				PaymentService.updateUserBalance(previousUser, sub.catalog.group);
			PaymentService.updateUserBalance(sub.user, sub.catalog.group);

			throw Ok("/contractAdmin/subscriptions/edit/"+sub.id,"souscription réattribuée");
		}

		view.form = form;
		view.title = "Réattribuer une souscription";
	}

}