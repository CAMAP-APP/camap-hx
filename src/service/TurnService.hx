package service;

using Lambda;

/**
	Turns of the alternating subscriptions : every other distribution of the catalog goes to the second member,
	unless the distribution (invertTurns) or the order (InvertSharedOrder) says otherwise.
**/
class TurnService {
	public static function getAlternatingSubscriptions(catalog:db.Catalog):Array<db.Subscription> {
		return db.Subscription.manager.search($catalog == catalog && $user2 != null).array();
	}

	/**
		For each distribution, is it the turn of the second member ? Same rule as UserOrder.getWhosTurn()
	**/
	public static function getTurns(catalog:db.Catalog):Map<Int, Bool> {
		var distributions = getDistributions(catalog);
		var turns = new Map<Int, Bool>();
		for (d in distributions)
			turns.set(d.id, isEven(d, distributions, catalog) != d.invertTurns);
		return turns;
	}

	/**
		To call after some dates have changed : each distribution gets its former turn back.
	**/
	public static function keepTurns(catalog:db.Catalog, turns:Map<Int, Bool>):Void {
		var distributions = getDistributions(catalog);
		for (d in distributions)
			setTurn(d, isEven(d, distributions, catalog), turns.get(d.id));
	}

	/**
		To call after some dates have changed : every other distribution again, from a date.
		The turns of the past distributions never change.
	**/
	public static function alternateFrom(catalog:db.Catalog, turns:Map<Int, Bool>, from:Date):Void {
		var distributions = getDistributions(catalog);
		var now = Date.now().getTime();
		var invertTurns = false;
		for (d in distributions) {
			var time = d.date.getTime();
			if (time >= from.getTime()) {
				var even = isEven(d, distributions, catalog);
				setTurn(d, even, time < now ? turns.get(d.id) : even != invertTurns);
			}
			invertTurns = d.invertTurns;
		}
	}

	static function getDistributions(catalog:db.Catalog):Array<db.Distribution> {
		return db.Distribution.manager.search($catalog == catalog && $date != null, {orderBy: [date, id]}, true).array();
	}

	static function isEven(distribution:db.Distribution, distributions:Array<db.Distribution>, catalog:db.Catalog):Bool {
		var start = catalog.startDate.getTime();
		var end = distribution.date.getTime();
		return distributions.count(d -> d.date.getTime() >= start && d.date.getTime() <= end) % 2 == 0;
	}

	static function setTurn(d:db.Distribution, even:Bool, isSecondMemberTurn:Bool):Void {
		var invertTurns = even != isSecondMemberTurn;
		if (d.invertTurns == invertTurns)
			return;
		d.invertTurns = invertTurns;
		d.update();
	}
}
