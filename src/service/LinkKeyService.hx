package service;

/**
	Clés des liens envoyés par email.
	Chaque clé porte sur un seul usage : même calcul que `common/link-keys.ts` de camap-ts,
	à modifier des deux côtés à la fois.
**/
class LinkKeyService {
	/** Lien « changer vos préférences de notification » **/
	public static function getNotificationsKey(userId:Int):String {
		return hash('notifications-$userId');
	}

	/** Lien « quitter ce groupe », valable pour un membre et un groupe **/
	public static function getQuitGroupKey(groupId:Int, userId:Int):String {
		return hash('quit-group-$groupId-$userId');
	}

	/** Lien « quittez ce groupe » de la messagerie : le même pour tous les destinataires, il exige une connexion **/
	public static function getQuitGroupFromMessageKey(groupId:Int):String {
		return hash('quit-group-from-message-$groupId');
	}

	/** Clé des liens de la messagerie envoyés avant la v3.1.5 **/
	public static function getLegacyQuitGroupFromMessageKey(groupId:Int):String {
		return hash('$groupId');
	}

	/** Clé à usage unique, non prévisible (`/dev/urandom`) **/
	public static function generateToken():String {
		var random = sys.io.File.read("/dev/urandom", true);
		var token = random.read(32).toHex();
		random.close();
		return token;
	}

	static function hash(value:String):String {
		return haxe.crypto.Sha1.encode(App.config.KEY + value);
	}
}
