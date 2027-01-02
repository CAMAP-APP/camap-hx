package service;
import Common;
import db.Distribution;
import db.Subscription;
import db.VolunteerRole;
import service.PaymentService.PaymentContext;
import tink.core.Error;

using Lambda;
using tools.DateTool;

/**
 * Distribution Service
 * @author web-wizard
 */
class DistributionService
{
	
	public static function checkMultiDistrib(d:db.MultiDistrib){

		var t = sugoi.i18n.Locale.texts;

		if (d.distribStartDate==null) {
			throw new Error(t._("This distribution has no date."));
		}else{		
			// distrib end date is the same day as distrib start date
			d.distribEndDate = new Date(d.distribStartDate.getFullYear(), d.distribStartDate.getMonth(), d.distribStartDate.getDate(), d.distribEndDate.getHours(), d.distribEndDate.getMinutes(), 0);
			d.update();
		}

		if ( d.orderStartDate==null || d.orderEndDate==null ) {
			throw new Error(t._("This distribution should have an order opening date and an order closing date."));
		}
		
		if (d.distribStartDate.getTime() < d.orderEndDate.getTime() ){
			throw new Error('La date de début de distribution doit se situer après la fermeture des commandes. (multidistrib#${d.id})');
		} 

		if (d.orderStartDate.getTime() > d.orderEndDate.getTime() ){
			throw new Error(t._("The orders end date must be set after the orders start date"));
		} 
		
	}
	
	/**
	 * checks if dates are correct and if that there is no other distribution in the same time range
	 *  and for the same contract and place
	 */
	public static function checkDistrib(d:db.Distribution) {

		var t = sugoi.i18n.Locale.texts;
		var view = App.current.view;
		var catalog = d.catalog;

		/*var distribs1;
		var distribs2;	
		var distribs3;	
		//We are checking that there is no existing distribution with an overlapping time frame for the same place and contract
		if (d.id == null) { //We need to check there the id as $id != null doesn't work in the manager.search
			//Looking for existing distributions with a time range overlapping the start of the about to be created distribution
			distribs1 = db.Distribution.manager.search($contract == c && $place == d.place && $date <= d.date && $end >= d.date, false);
			//Looking for existing distributions with a time range overlapping the end of the about to be created distribution
			distribs2 = db.Distribution.manager.search($contract == c && $place == d.place && $date <= d.end && $end >= d.end, false);	
			//Looking for existing distributions with a time range included in the time range of the about to be created distribution		
			distribs3 = db.Distribution.manager.search($contract == c && $place == d.place && $date >= d.date && $end <= d.end, false);	
		}
		else {
			//Looking for existing distributions with a time range overlapping the start of the about to be created distribution
			distribs1 = db.Distribution.manager.search($contract == c && $place == d.place && $date <= d.date && $end >= d.date && $id != d.id, false);
			//Looking for existing distributions with a time range overlapping the end of the about to be created distribution
			distribs2 = db.Distribution.manager.search($contract == c && $place == d.place && $date <= d.end && $end >= d.end && $id != d.id, false);	
			//Looking for existing distributions with a time range included in the time range of the about to be created distribution		
			distribs3 = db.Distribution.manager.search($contract == c && $place == d.place && $date >= d.date && $end <= d.end && $id != d.id, false);	
		}
			
		if (distribs1.length != 0 || distribs2.length != 0 || distribs3.length != 0) {
			throw new Error(t._("There is already a distribution at this place overlapping with the time range you've selected."));
		}*/
		
		var catalogStartDate = DateTool.setHourMinute(catalog.startDate,0,0);
		var catalogEndDate = DateTool.setHourMinute(catalog.endDate,23,59);

		if (d.date.getTime() > catalogEndDate.getTime()){
			throw new Error(t._("The date of the delivery must be prior to the end of the catalog (::contractEndDate::)", {contractEndDate:view.hDate(catalog.endDate)}));
		}

		if (d.date.getTime() < catalogStartDate.getTime()){
			throw new Error(t._("The date of the delivery must be after the begining of the catalog (::contractBeginDate::)", {contractBeginDate:view.hDate(catalog.startDate)}));
		} 

		if (d.date.getTime() < d.orderEndDate.getTime() ){
			throw new Error('La date de début de distribution doit se situer après la fermeture des commandes. (distrib#${d.id})');
		} 
		
		if ( catalog.type == db.Catalog.TYPE_VARORDER && d.orderStartDate.getTime() > d.orderEndDate.getTime() ) {
			throw new Error(t._("The orders end date must be set after the orders start date !"));
		}			
	}

	 /**
	  	Creates a new distribution (attendance to a multidistribution)
		@deprecated
	  */
	 public static function create(contract:db.Catalog,date:Date,end:Date,placeId:Int,orderStartDate:Date,orderEndDate:Date,?distributionCycle:db.DistributionCycle,?dispatchEvent=true,?md:db.MultiDistrib):db.Distribution {

		var d = new db.Distribution();
		d.catalog = contract;
		d.date = date;
		d.place = db.Place.manager.get(placeId);
		//d.distributionCycle = distributionCycle;

		if(contract.type==db.Catalog.TYPE_VARORDER){
			d.orderStartDate = orderStartDate;
		}
		d.orderEndDate = orderEndDate;

		//end date cleaning			
		if (end == null) {
			d.end = DateTools.delta(d.date, 1000.0 * 60 * 60);
		} else {
			d.end = new Date(d.date.getFullYear(), d.date.getMonth(), d.date.getDate(), end.getHours(), end.getMinutes(), 0);
		} 
		
		//link to a multiDistrib
		if(md==null){
			md = db.MultiDistrib.get(d.date, d.place, true);
		}
		if(md==null){
			md = createMd(d.place, d.date, d.end, orderStartDate, orderEndDate,[] );
		}
		d.multiDistrib = md;

		//check role if needed
		var roles = service.VolunteerService.getRolesFromContract(contract);
		if(roles.length>0){			
			var roleIds = md.getVolunteerRoleIds();
			roleIds = roleIds.concat(roles.map( function(r) return r.id ));
			md.volunteerRolesIds = roleIds.join(",");
		}
		
		md.update();
		
		checkDistrib(d);
		
		if(distributionCycle == null && dispatchEvent) {
			var e :Event = NewDistrib(d);
			App.current.event(e);
		}
		
		if ( d.date == null ) {
			return d;
		} else {
			d.insert();
			return d;
		}
	}

	public static function createMd(place:db.Place,distribStartDate:Date,distribEndDate:Date,orderStartDate:Date,orderEndDate:Date,contractIds:Array<Int>,?cycle:db.DistributionCycle):db.MultiDistrib{

		
		if(db.MultiDistrib.get(distribStartDate,place) != null){
			throw new Error(Conflict,'Il y a déjà une distribution à cette date.');
		}
		
		var md = new db.MultiDistrib();
		md.group = place.group;
		md.place = place;
		md.distribStartDate = distribStartDate;
		md.distribEndDate 	= distribEndDate;
		md.orderStartDate 	= orderStartDate;
		md.orderEndDate 	= orderEndDate;
		if(cycle!=null) md.distributionCycle = cycle;
		md.place = place;
		

		//add default general roles
		var roles = service.VolunteerService.getRolesFromGroup(place.group);
		var generalRoles = Lambda.array(Lambda.filter(roles,function(r) return r.catalog==null && r.enabledByDefault == true));
		md.volunteerRolesIds = generalRoles.map( function(r) return Std.string(r.id) ).join(",");
		md.insert();
			
		checkMultiDistrib(md);

		for( cid in contractIds){
			var contract = db.Catalog.manager.get(cid,false);
			service.DistributionService.participate(md,contract);
		}

		return md;
	}

	/**
		Edit a multidistrib.		
	**/
	public static function editMd(md:db.MultiDistrib, place:db.Place,distribStartDate:Date,distribEndDate:Date,orderStartDate:Date,orderEndDate:Date,?overrideDates=false):db.MultiDistrib{
		
		md.lock();

		if(db.MultiDistrib.manager.select($distribStartDate==distribStartDate && $place==place && $id!=md.id) != null){
			throw new Error(Conflict,'Il y a déjà une distribution à cette date.');
		}

		var oldDistrib = {
			distribStartDate : md.distribStartDate,
			distribEndDate   : md.distribEndDate,
			orderStartDate   : md.orderStartDate,
			orderEndDate     : md.orderEndDate,
		};

		md.distribStartDate = distribStartDate;
		md.distribEndDate 	= distribEndDate;
		md.orderStartDate 	= orderStartDate;
		md.orderEndDate 	= orderEndDate;
		md.place = place;
		md.update();

		checkMultiDistrib(md);

		// alternating subscriptions : a date that moves after another one does not change the turns
		var turnsByCatalog = [for (d in md.getDistributions())
			if (TurnService.getAlternatingSubscriptions(d.catalog).length > 0) {catalog: d.catalog, turns: TurnService.getTurns(d.catalog)}
		];

		//update related distributions
		for( d in md.getDistributions()){
			d.lock();
			d.date  = distribStartDate;
			d.end   = distribEndDate;
			d.place = place;			
			
			if(overrideDates || d.orderStartDate==null){
				d.orderStartDate = md.orderStartDate;
				d.orderEndDate = md.orderEndDate;
			}else{
				//update startDate and endDate if was the same
				if(d.orderStartDate.getTime()==oldDistrib.orderStartDate.getTime()){
					d.orderStartDate = md.orderStartDate;
				}
				if(d.orderEndDate.getTime()==oldDistrib.orderEndDate.getTime()){
					d.orderEndDate = md.orderEndDate;
				}
			}
			d.update();
		}

		//sync
		for( d in md.getDistributions()){
			d.lock();
			
			d.update();
		}

		for (former in turnsByCatalog)
			TurnService.keepTurns(former.catalog, former.turns);

		return md;
	}

	/**
		Delete a multidistribution
	**/
	public static function deleteMd(md:db.MultiDistrib){
		var t = sugoi.i18n.Locale.texts;
		md.lock();

		if (md.distribStartDate.getTime() < Date.now().getTime()) {
			throw new Error("Vous ne pouvez pas supprimer une distribution passée.");
		}
		//all the checks first : nothing is deleted if one of them fails
		for(d in md.getDistributions()){
			checkCancelParticipation(d);
		}

		App.current.event(PreDeleteMultiDistrib(md));

		//will delete participations and related orders if qt is zero
		for(d in md.getDistributions()){
			cancelParticipation(d,false);
		}

		
		md.delete();
	}

	/**
		Participate to a multidistrib.
	**/
	public static function participate(md:db.MultiDistrib,catalog:db.Catalog){
		var t = sugoi.i18n.Locale.texts;
		md.lock();

		for( d in md.getDistributions()){
			if(d.catalog.id==catalog.id){
				throw new Error(t._("This vendor is already participating to this distribution"));
			}
		}

		if( catalog.type == db.Catalog.TYPE_VARORDER){
			if(md.orderStartDate==null || md.orderEndDate==null){
				var url = "/distribution/editMd/" + md.id;
				throw new Error(t._("You can't participate to this distribution because no order start date has been defined. <a href='::url::' target='_blank'>Please update the general distribution first</a>.",{url:url}));
			}
		}

		// each date costs something to the members. A minimum over the duration of the contract does not change with a new date
		if ((catalog.isConstantOrdersCatalog() || catalog.distribMinOrdersTotal > 0)
			&& db.Subscription.manager.count($catalogId == catalog.id) > 0) {
			throw new Error("Vous ne pouvez pas participer à cette distribution car il y a déjà des souscriptions : cela augmenterait l'engagement des adhérents sans leur accord.");
		}

		md.deleteProductsExcerpt();

		var orderStartDate = md.orderStartDate;
		var orderEndDate = md.orderEndDate;
		if ( catalog.orderStartDaysBeforeDistrib != null && catalog.orderStartDaysBeforeDistrib != 0 ) {
			orderStartDate = DateTools.delta( md.distribStartDate, -1000.0 * 60 * 60 * 24 * catalog.orderStartDaysBeforeDistrib );
		}

		if ( catalog.orderEndHoursBeforeDistrib != null && catalog.orderEndHoursBeforeDistrib != 0 ) {
			orderEndDate = DateTools.delta( md.distribStartDate, -1000.0 * 60 * 60 * catalog.orderEndHoursBeforeDistrib );
		}

		var d = create( catalog, md.distribStartDate, md.distribEndDate, md.place.id, orderStartDate, orderEndDate, null, true, md );

		return d;
	}

	 /**
	  *  Modifies an existing distribution and prevents distribution overlapping and other checks
	  	@deprecated !
	 */
	 public static function edit(d:db.Distribution,date:Date,end:Date,placeId:Int,orderStartDate:Date,orderEndDate:Date,?dispatchEvent=true):db.Distribution {

		//We prevent others from modifying it
		d.lock();
		var t = sugoi.i18n.Locale.texts;

		//cannot change to a different date than the multidistrib
		if(date.toString().substr(0,10) != d.multiDistrib.distribStartDate.toString().substr(0,10) ){
			if(d.multiDistrib.getDistributions().length==1){
				//can change if its the only one
				d.multiDistrib.lock();
				d.multiDistrib.distribStartDate = date;
				d.multiDistrib.distribEndDate = end; 
				if(d.catalog.type==db.Catalog.TYPE_VARORDER){
					d.multiDistrib.orderStartDate = orderStartDate;
				}
				d.multiDistrib.orderEndDate = orderEndDate;

				d.multiDistrib.update();
			}else{
				throw new Error(t._("The distribution date is different from the date of the general distribution."));
			}
			
		}

		//cannot change the place
		if(placeId != d.multiDistrib.place.id ){
			if(d.multiDistrib.getDistributions().length==1){
				//can change if its the only one
				d.multiDistrib.lock();
				d.multiDistrib.place = db.Place.manager.get(placeId);
				d.multiDistrib.update();
			}else{
				throw new Error(t._("The distribution place is different from the place of the general distribution."));
			}			
		}

		d.date = date;
		d.place = db.Place.manager.get(placeId);
		if(d.catalog.type==db.Catalog.TYPE_VARORDER){
			d.orderStartDate = orderStartDate;
		}
		d.orderEndDate = orderEndDate;
		
					
		if (end == null) {
			d.end = DateTools.delta(d.date, 1000.0 * 60 * 60);
		} else {
			d.end = new Date(d.date.getFullYear(), d.date.getMonth(), d.date.getDate(), end.getHours(), end.getMinutes(), 0);
		} 
		
		checkDistrib(d);

		if(dispatchEvent) App.current.event(EditDistrib(d));
		
		if (d.date == null){
			return d;
		} else {
			d.update();
			return d;
		}
	}

	/**
		Edit attendance of a vendor to a multidistribution
	**/
	public static function editAttendance(d:db.Distribution,orderStartDate:Date,orderEndDate:Date,?dispatchEvent=true):db.Distribution {

		//We prevent others from modifying it
		d.lock();
		var t = sugoi.i18n.Locale.texts;
	
		if(d.catalog.type==db.Catalog.TYPE_VARORDER){
			d.orderStartDate = orderStartDate;
		}
		d.orderEndDate = orderEndDate;
		
		checkDistrib(d);

		if(dispatchEvent) App.current.event(EditDistrib(d));
		
		if (d.date == null){
			return d;
		} else {
			d.update();
			return d;
		}
	}

	/**
		Subscriptions with a basket in a distribution, whose members are absent on the date it would be shifted to
		@param orders orders of the distribution
	**/
	public static function getAbsentSubscriptions(orders:Array<db.UserOrder>, target:db.Distribution):Array<db.Subscription> {
		var subscriptions = new Array<db.Subscription>();
		for (order in orders) {
			var subscription = order.subscription;
			if (subscription == null || !(order.quantity > 0) || subscriptions.exists(s -> s.id == subscription.id))
				continue;
			if (subscription.isAbsentAt(target))
				subscriptions.push(subscription);
		}
		return subscriptions;
	}

	/**
		shift a distribution 
		@param keepTurns if false, the alternating subscriptions take turns again in the new order of the dates,
		and the members whose turns have changed receive a mail
	**/
	public static function shiftDistribution(d:db.Distribution,newMd:db.MultiDistrib,dispatchEvent:Bool,?keepTurns=true){

		//We prevent others from modifying it
		var t = sugoi.i18n.Locale.texts;

		//Distribution shift
		if(newMd.id==d.multiDistrib.id){
			throw "Multidistrib is the same. No need to shift";
		}

		//Chek that the new date is between catalog.startDate and catalog.endDate
		// https://mantisbt.amap44.org/view.php?id=217
		if (newMd.distribStartDate.getTime() < DateTool.setHourMinute(d.catalog.startDate, 0, 0).getTime()
			|| newMd.distribStartDate.getTime() > DateTool.setHourMinute(d.catalog.endDate, 23, 59).getTime()) {
			throw new Error(t._("The new distribution date is not between the catalog start and end date."));
		}

		var oldMd = d.multiDistrib;

		//check that the vendor does not already participate
		var existingDistribution = newMd.getDistributionForContract(d.catalog);
		var orders = d.getOrders().array();

		// the postponed baskets of the absent members are cancelled : https://mantisbt.amap44.org/view.php?id=247
		var absentSubscriptions = existingDistribution == null ? [] : getAbsentSubscriptions(orders, existingDistribution);
		var isCancelled = function(order:db.UserOrder):Bool {
			return order.subscription != null && absentSubscriptions.exists(s -> s.id == order.subscription.id);
		}
		var absentSharesBefore = absentSubscriptions.map(s -> s.getShares());
		var cancelledBaskets = absentSubscriptions.map(function(s) {
			var order = orders.find(o -> o.quantity > 0 && o.subscription != null && o.subscription.id == s.id);
			return {subscription: s, member: order.user2 != null && order.getWhosTurn(d) ? order.user2 : order.user};
		});

		var catalog = d.catalog;
		var alternatingSubscriptions = TurnService.getAlternatingSubscriptions(catalog);
		var sharesBefore = alternatingSubscriptions.map(s -> s.getShares());
		var turns = TurnService.getTurns(catalog);
		var movedTurn = turns.get(d.id);
		var basketsBefore = keepTurns ? [] : alternatingSubscriptions.map(s -> TurnMailService.getBaskets(s, turns));
		var oldDate = d.date;
		var firstDate = d.date.getTime() < newMd.distribStartDate.getTime() ? d.date : newMd.distribStartDate;

		if (existingDistribution != null){
			// already participate: merge orders
			for (order in orders.filter(isCancelled)) {
				order.lock();
				order.delete();
			}
			orders = orders.filter(order -> !isCancelled(order));
			for (order in orders) {
				order.lock();
				order.distribution = existingDistribution;
				order.update();
			}
			var quantities = d.quantities;
			var distributionId = d.id;
			d.lock();
			d.delete();
			for (subscription in db.Subscription.manager.search($catalog == catalog))
				moveAbsence(subscription, distributionId, existingDistribution.id);
			d = existingDistribution;
			d.lock();
			d.quantities += quantities;
			d.update();
		} else {
			// no existing distribution, move the current one to the new multidistrib
			d.lock();

			//set new multidistrib, its place and its dates
			d.multiDistrib = newMd;
			d.place = newMd.place;
			d.date = newMd.distribStartDate;
			d.end = newMd.distribEndDate;
			d.orderStartDate = newMd.orderStartDate;
			d.orderEndDate = newMd.orderEndDate;
			d.update();

		}

		/**
		 * Update roles 
		 */
		oldMd.lock();
		newMd.lock();
		
		// get roles from oldMd linked to distribution to move
		var roles = oldMd.getVolunteerRoles();

		// loop on roles to get roles linked to catalog
		var mdRoles = newMd.getVolunteerRoles();
		var rolesToMove = [];
		var catalogRoles = service.VolunteerService.getRolesFromContract(d.catalog);
		
		for (role in roles) {
			if (Lambda.has(catalogRoles, role)) {
				rolesToMove.push(role);
			}
		}
		
		// remove Volunters affected by the shift (postponed distribution)
		var volunteers = oldMd.getVolunteers();
		for (volunteer in volunteers) {
			if (rolesToMove.has(volunteer.volunteerRole)) {
				volunteer.lock();
				volunteer.delete();
			}
		}

		// remove roles from oldMd linked to distribution
		var oldVolunteers = oldMd.volunteerRolesIds;
		if(oldVolunteers == null) oldVolunteers = '';
		oldMd.volunteerRolesIds = oldVolunteers.split(",").filter(r -> rolesToMove.map(r -> Std.string(r.id)).indexOf(r) == -1).join(",");

		// add enabled catalog roles to newMd
		var newVolunteers = newMd.volunteerRolesIds;
		if(newVolunteers == null) newVolunteers = '';
		newMd.volunteerRolesIds = newVolunteers.split(",").concat(rolesToMove.map(r -> Std.string(r.id))).join(",");

		oldMd.update();
		newMd.update();	

		/* 
		FORBID THIS WITH CREDIT CARD PAYMENTS 
		because it would make the order and payment ops out of sync
		*/
		//different multidistrib id : assign orders to the newMd baskets
		for ( o in orders ){
			o.lock();
			//find new basket
			o.basket = db.Basket.getOrCreate(o.user, newMd);
			o.update();
		}

		//renumbering baskets
		for( b in newMd.getBaskets()){
			b.renumber();
		}

		//extends subscriptions
		var ss = new SubscriptionService();
		ss.adminMode = true;

		//get subscriptions that were concerned by this distribution
		var subscriptions = Subscription.manager.search($catalog==d.catalog && $startDate <= d.date && $endDate >= oldMd.distribStartDate , true );
		for ( sub in subscriptions ){
			//if the subscription is closing before the new date, extends it
			if(sub.endDate.getTime() < newMd.getDate().getTime()){
				ss.updateSubscription( sub, sub.startDate, newMd.getDate() );
			}					
		}

		/**
		2020-03-04 francois :
		il peut se produire un bug pour une souscription concernée par la distrib reportée, si cette souscription est terminée de maniere anticipée.
		le code actuel va reporter sa date de fin à la distrib reportée, ce qui va certainement englober d'autres distribs non souhaitées.
		**/

		checkDistrib(d);

		if (alternatingSubscriptions.length > 0) {
			if (keepTurns) {
				TurnService.keepTurns(catalog, turns);
				// orders merged into a distribution with another turn
				if (movedTurn != turns.get(d.id)) {
					for (order in orders) {
						if (order.user2 == null)
							continue;
						order.lock();
						if (order.hasInvertSharedOrder())
							order.flags.unset(InvertSharedOrder);
						else
							order.flags.set(InvertSharedOrder);
						order.update();
					}
				}
			} else {
				TurnService.alternateFrom(catalog, turns, firstDate);
			}
		}

		// once the turns are up to date
		var overpaidMembers = [for (i in 0...absentSubscriptions.length) findOverpaid(absentSharesBefore[i], absentSubscriptions[i].getShares())].filter(m -> m != null);
		if (overpaidMembers.length > 0)
			throw new Error('Report impossible à cette date : des adhérents y sont absents, et une fois leur panier du ${Formatting.dDate(oldDate)} annulé, ils auraient payé plus que le montant de leurs commandes (${overpaidMembers.map(m -> m.getName()).join(", ")}). Choisissez une date à laquelle ce contrat n\'a pas encore de distribution.');
		for (subscription in absentSubscriptions)
			SubscriptionService.createOrUpdateTotalOperation(subscription);

		if (alternatingSubscriptions.length > 0) {
			for (i in 0...alternatingSubscriptions.length) {
				var subscription = alternatingSubscriptions[i];
				var member = findOverpaid(sharesBefore[i], subscription.getShares());
				if (member != null)
					throw new Error('Vous ne pouvez pas reprendre l\'alternance dans le nouvel ordre des dates : ${member.getName()} aurait payé plus que le montant de sa part. Choisissez plutôt que chaque adhérent garde ses paniers.');
				SubscriptionService.createOrUpdateTotalOperation(subscription);
			}

			if (!keepTurns)
				notifyTurns(alternatingSubscriptions, basketsBefore, oldDate, newMd.distribStartDate);
		}

		if (cancelledBaskets.length > 0)
			notifyAbsences(cancelledBaskets, oldDate, newMd.distribStartDate);

		if(dispatchEvent) App.current.event(EditDistrib(d));

		return d;
	}

	static function notifyAbsences(baskets:Array<AbsenceMailService.CancelledBasket>, oldDate:Date, newDate:Date):Void {
		var unreachable = new Array<String>();
		for (basket in baskets) {
			for (result in AbsenceMailService.notify(basket, oldDate, newDate)) {
				if (!result.isSent)
					unreachable.push(StringTools.htmlEscape(result.member.getName()));
			}
		}
		var names = baskets.map(b -> StringTools.htmlEscape(b.member.getName())).join(", ");
		var session = App.current.session;
		session.addMessage('Paniers annulés pour absence à la nouvelle date : ${baskets.length} ($names). Pensez à prévenir le producteur.');
		if (unreachable.length > 0)
			session.addMessage("Ces adhérents n'ont pas d'adresse mail valide, pensez à les prévenir de l'annulation : " + unreachable.join(", ") + ".", true);
	}


	/**
		Nobody may have paid more than their orders once this distribution is removed.
	**/
	static function checkNoRefund(d:db.Distribution, subscriptions:Array<db.Subscription>):Void {
		for (subscription in subscriptions) {
			var before = subscription.getShares();
			var member = findOverpaid(before, subscription.getSharesWithout(d));
			if (member != null)
				throw new Error('Vous ne pouvez pas annuler cette distribution : ${member.getName()} aurait payé plus que le montant de sa souscription. Vous pouvez cependant la reporter, avec le bouton "Dates".');
		}
	}

	static function notifyTurns(subscriptions:Array<db.Subscription>, basketsBefore:Array<Array<TurnMailService.Basket>>, oldDate:Date, newDate:Date):Void {
		var turns = TurnService.getTurns(subscriptions[0].catalog);
		var results = [];
		for (i in 0...subscriptions.length) {
			var baskets = TurnMailService.getBaskets(subscriptions[i], turns);
			results = results.concat(TurnMailService.notify(subscriptions[i], basketsBefore[i], baskets, oldDate, newDate));
		}
		var getNames = function(isSent:Bool):String {
			return results.filter(r -> r.isSent == isSent).map(r -> StringTools.htmlEscape(r.member.getName())).join(", ");
		}
		var session = App.current.session;
		if (results.length == 0)
			session.addMessage("Aucun tour n'a changé pour les souscriptions alternées : aucun mail n'a été envoyé.");
		if (getNames(true) != "")
			session.addMessage("Les tours ont changé, un mail a été envoyé à : " + getNames(true) + ".");
		if (getNames(false) != "")
			session.addMessage("Les tours ont changé, mais ces adhérents n'ont pas d'adresse mail valide, pensez à les prévenir : " + getNames(false) + ".", true);
	}

	/**
		First member who has now paid more than their orders
	**/
	static function findOverpaid(before:Array<SubscriptionShare>, after:Array<SubscriptionShare>):Null<db.User> {
		for (share in after) {
			var previous = before.find(s -> s.user.id == share.user.id);
			if (share.balance > 0 && (previous == null || share.balance > previous.balance))
				return share.user;
		}
		return null;
	}

	/**
		The turns of alternating subscriptions depend on the number of previous distributions : only the last ones can be removed
	**/
	static function checkTurns(d:db.Distribution):Void {
		var catalog = d.catalog;
		var date = d.date;
		var id = d.id;
		if (TurnService.getAlternatingSubscriptions(catalog).length == 0
			|| db.Distribution.manager.count($catalog == catalog && $date >= date && $id != id) == 0)
			return;
		throw new Error('Vous ne pouvez pas annuler cette distribution : ${catalog.name} a des souscriptions alternées entre deux adhérents, dont les tours seraient inversés pour les distributions suivantes. Vous pouvez cependant la reporter, avec le bouton "Dates".');
	}

	/**
		Checks that the participation of a farmer can be cancelled.
		Same rules in camap-ts : CatalogDistributionsService
	**/
	static function checkCancelParticipation(d:db.Distribution):Void {
		if (d.multiDistrib.distribStartDate.getTime() < Date.now().getTime()) {
			throw new Error("Vous ne pouvez pas annuler une distribution passée.");
		}

		checkTurns(d);
		checkNoRefund(d, db.Subscription.manager.search($catalog == d.catalog).array());
	}

	/**
	 *  Cancel participation of a farmer to a multidistrib
	 */
	public static function cancelParticipation(d:db.Distribution,?dispatchEvent=true) {
		checkCancelParticipation(d);

		var subscriptions = db.Subscription.manager.search($catalog == d.catalog).array();
		// the turns of the members who share the payments may change even without any order
		var changedSubscriptions = subscriptions.filter(s -> s.splitPayments
			|| db.UserOrder.manager.count($subscription == s && $distribution == d) > 0);
		if (subscriptions.length > 0) {
			App.current.session.addMessage("Attention, vous avez déjà des souscriptions enregistrées pour ce contrat. Si vous supprimez des distributions, le montant à payer va varier.", true);
		}

		var contract = d.catalog;
		d.lock();
		if (dispatchEvent) {
			App.current.event(DeleteDistrib(d));
		}

		//erase zero qt orders
		for ( order in d.getOrders() ){
			if(order.quantity==0.0 || order.quantity==0) {
				order.lock();
				order.delete();
			}
		}

		//uncheck volunteers roles
		var roles = service.VolunteerService.getRolesFromContract(d.catalog);
		if(roles.length>0){			
			var roleIds = d.multiDistrib.getVolunteerRoleIds();
			for( roleId in roleIds.copy()){
				
				if(Lambda.find(roles, function(r) return r.id==roleId)!=null){
					roleIds.remove(roleId);
				} 
			}
			d.multiDistrib.lock();
			d.multiDistrib.volunteerRolesIds = roleIds.join(",");
			d.multiDistrib.update();
		}

		d.multiDistrib.deleteProductsExcerpt();

		if (subscriptions.length > 0) {
			reduceMinimum(contract);
		}
		var distributionId = d.id;
		d.delete();

		for (subscription in subscriptions) {
			removeAbsence(subscription, distributionId);
		}
		for (subscription in changedSubscriptions) {
			SubscriptionService.createOrUpdateTotalOperation(subscription);
		}
	}

	/**
		The minimum over the duration of the contract follows the number of distributions, one of which is about to be deleted
	**/
	static function reduceMinimum(catalog:db.Catalog):Void {
		if (!catalog.isVariableOrdersCatalog() || !(catalog.catalogMinOrdersTotal > 0))
			return;
		catalog.lock();
		var distributionsNb = db.Distribution.manager.count($catalog == catalog);
		if (distributionsNb < 2)
			return;
		var before = catalog.catalogMinOrdersTotal;
		catalog.catalogMinOrdersTotal = Formatting.roundTo(before * (distributionsNb - 1) / distributionsNb, 2);
		catalog.update();
		App.current.session.addMessage('${catalog.name} : le minimum de commandes sur la durée du contrat passe de ${before} € à ${catalog.catalogMinOrdersTotal} €, en proportion des distributions restantes.');
	}

	/**
		The absences follow a distribution merged into another one
	**/
	static function moveAbsence(subscription:db.Subscription, fromId:Int, toId:Int):Void {
		if (subscription.absentDistribIds == null)
			return;
		var ids = subscription.absentDistribIds.split(",").map(Std.parseInt);
		if (!ids.has(fromId))
			return;
		subscription.lock();
		subscription.absentDistribIds = ids.map(id -> id == fromId ? toId : id).join(",");
		subscription.update();
	}

	static function removeAbsence(subscription:db.Subscription, distributionId:Int):Void {
		if (subscription.absentDistribIds == null)
			return;
		var ids = subscription.absentDistribIds.split(",");
		var keptIds = ids.filter(id -> Std.parseInt(id) != distributionId);
		if (keptIds.length == ids.length)
			return;
		subscription.lock();
		subscription.absentDistribIds = keptIds.length == 0 ? null : keptIds.join(",");
		subscription.update();
	}

	/**
	 *  Computes the correct start and end dates
	 *  @param dc - 
	 *  @param datePointer - 
	 */
	public static function getDates(dc:db.DistributionCycle, datePointer:Date) {

		//Generic variables 
		var t = sugoi.i18n.Locale.texts;

		var startDate = new Date(datePointer.getFullYear(),datePointer.getMonth(),datePointer.getDate(),dc.startHour.getHours(),dc.startHour.getMinutes(),0);
		var orderStartDate = null;
		var orderEndDate = null;
		//if (dc.contract.type == db.Catalog.TYPE_VARORDER){
			
			if (dc.daysBeforeOrderEnd == null || dc.daysBeforeOrderStart == null) throw new Error(t._("daysBeforeOrderEnd or daysBeforeOrderStart is null"));
			
			var a = DateTools.delta(startDate, -1.0 * dc.daysBeforeOrderStart * 1000 * 60 * 60 * 24);
			var h : Date = dc.openingHour;
			orderStartDate = new Date(a.getFullYear(), a.getMonth(), a.getDate(), h.getHours(), h.getMinutes(), 0);
			
			var a = DateTools.delta(startDate, -1.0 * dc.daysBeforeOrderEnd * 1000 * 60 * 60 * 24);
			var h : Date = dc.closingHour;
			orderEndDate = new Date(a.getFullYear(), a.getMonth(), a.getDate(), h.getHours(), h.getMinutes(), 0);			
		//}
		return { date: startDate, orderStartDate: orderStartDate, orderEndDate: orderEndDate };
	}

	/**
	 *  Creates all the distributions from the first date
	 *  @param dc - 
	 */
	static function createCycleDistribs(dc:db.DistributionCycle,contractIds:Array<Int>) {

		//Generic variables 
		var t = sugoi.i18n.Locale.texts;

		//switch end date to 23:59 to avoid the last distribution to be skipped
		dc.endDate = tools.DateTool.setHourMinute(dc.endDate,23,59);
		
		if (dc.id == null) throw new Error(t._("this distributionCycle has not been recorded"));
		
		//iterations
		//For first distrib
		var datePointer = new Date(dc.startDate.getFullYear(), dc.startDate.getMonth(), dc.startDate.getDate(), 12, 0, 0);
		//why hour=12 ? because if we set hour to 0, it switch to 23 (-1) or 1 (+1) on daylight saving time switch dates, thus changing the day!!
		var firstDistribDate = new Date(datePointer.getFullYear(),datePointer.getMonth(),datePointer.getDate(),dc.startHour.getHours(),dc.startHour.getMinutes(),0);
		for(i in 0...100) {

			if(i != 0){ //All distribs except the first one
				var oneDay = 1000 * 60 * 60 * 24.0;
				switch(dc.cycleType) {
					case Weekly :
						datePointer = DateTools.delta(datePointer, oneDay * 7.0);
						//App.log("on ajoute "+(oneDay * 7.0)+"millisec pour ajouter 7 jours");
						//App.log('pointer : $datePointer');
						
					case BiWeekly : 	
						datePointer = DateTools.delta(datePointer, oneDay * 14.0);
						
					case TriWeekly : 	
						datePointer = DateTools.delta(datePointer, oneDay * 21.0);
						
					case Monthly :
						var n = tools.DateTool.getWhichNthDayOfMonth(firstDistribDate);
						var dayOfWeek = firstDistribDate.getDay();
						var nextMonth = new Date(datePointer.getFullYear(), datePointer.getMonth() + 1, 1, 0, 0, 0);
						datePointer = tools.DateTool.getNthDayOfMonth(nextMonth.getFullYear(), nextMonth.getMonth(), dayOfWeek, n);
						if (datePointer.getMonth() != nextMonth.getMonth()) {
							datePointer = tools.DateTool.getNthDayOfMonth(nextMonth.getFullYear(), nextMonth.getMonth(), dayOfWeek, n - 1);
						}
				}
			}
					
			//stop if cycle end is reached
			if (datePointer.getTime() > dc.endDate.getTime()) {				
				break;
			}
			
			var dates = getDates(dc, datePointer);
			
			createMd(
				dc.place,
				dates.date,
				new Date(datePointer.getFullYear(),datePointer.getMonth(),datePointer.getDate(),dc.endHour.getHours(),dc.endHour.getMinutes(),0),
				dates.orderStartDate,
				dates.orderEndDate,
				contractIds,
				dc
			);

		}
	}
	
	/**
	 *   Deletes all distributions which are part of this cycle
	 *  @param cycle - 
	 */
	public static function deleteDistribCycle(cycle:db.DistributionCycle):Array<String>{

		cycle.lock();
		var messages = [];
		
		var children = db.MultiDistrib.manager.search($distributionCycle == cycle, true);
				
		for ( d in children ){			
			try{
				deleteMd(d);
			}catch(e:tink.core.Error){
				messages.push(e.message);
			}
		}

		cycle.delete();
		return messages;
	}

	 /**
	  *  Creates a new distribution cycle
	  */
	 public static function createCycle(group:db.Group,cycleType:db.DistributionCycle.CycleType,startDate:Date,endDate:Date,
	 startHour:Date,endHour:Date,daysBeforeOrderStart:Null<Int>,daysBeforeOrderEnd:Null<Int>,openingHour:Null<Date>,closingHour:Null<Date>,
	 placeId:Int,contractIds:Array<Int>):db.DistributionCycle {

		 //Generic variables 
		var t = sugoi.i18n.Locale.texts;
		var view = App.current.view;
		
		var dc = new db.DistributionCycle();
		dc.group = group;
		dc.cycleType = cycleType;
		dc.startDate = startDate;
		dc.endDate = endDate;
		dc.startHour = startHour;
		dc.endHour = endHour;
		dc.place = db.Place.manager.get(placeId);
		dc.daysBeforeOrderStart = daysBeforeOrderStart;
		dc.daysBeforeOrderEnd = daysBeforeOrderEnd;
		dc.openingHour = openingHour;
		dc.closingHour = closingHour;			
		
				
		/*if (dc.endDate.getTime() > contract.endDate.getTime()) {
			throw new Error(t._("The date of the delivery must be prior to the end of the contract (::contractEndDate::)", {contractEndDate:view.hDate(contract.endDate)}));
		}
		if (dc.startDate.getTime() < contract.startDate.getTime()) {
			throw new Error(t._("The date of the delivery must be after the begining of the contract (::contractBeginDate::)", {contractBeginDate:view.hDate(contract.startDate)}));
		}*/

		/*if(dispatchEvent){
			App.current.event(NewDistribCycle(dc));
		}*/
		
		dc.insert();
		createCycleDistribs(dc,contractIds);

		return dc;

	}


}