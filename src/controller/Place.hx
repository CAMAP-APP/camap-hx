package controller;

/**
 *  Place controller
 */
class Place extends Controller
{

	public function new()
	{
		super();
		addBc('amapadmin',"Admin","amapadmin");
		addBc('places',"Lieux","place");
	}

	/**
		Places are managed by the administrators of the group
	**/
	function checkIsGroupAdmin():Void {
		if (!app.user.isAmapManager()) throw Error("/", t._("Access forbidden"));
	}

	/**
		The places are managed by the camap-ts groupPlaces module
	**/
	@tpl('amapadmin/places.mtt')
	function doDefault(){
		checkIsGroupAdmin();
		view.args = {groupId: app.user.getGroup().id};
	}
	
	@tpl('place/view.mtt')
	function doView(place:db.Place) {
		view.place = place;
		
		//build adress for google maps
		var addr = "";
		if (place.address1 != null) addr += place.address1;
		if (place.address2 != null) addr += ", " + place.address2;
		if (place.zipCode != null) addr += " " + place.zipCode;
		if (place.city != null) addr += " " + place.city;
	
		view.addr = view.escapeJS(addr);
	}
}
