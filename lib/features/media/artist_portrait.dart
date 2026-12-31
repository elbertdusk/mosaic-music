import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/design.dart';

class ArtistPortrait extends StatelessWidget {
  const ArtistPortrait(this.artist, {super.key, this.size = 52});
  final Map<String, dynamic> artist;
  final double size;
  @override
  Widget build(BuildContext context) {
    final url = Uri.tryParse(artist['photo'] as String? ?? '');
    final name = (artist['name'] as String).trim();
    final placeholder = ColoredBox(
      color: const Color(0xff193747),
      child: Center(
        child: Text(
          name.isEmpty
              ? '♪'
              : String.fromCharCode(name.runes.first).toUpperCase(),
          style: TextStyle(
            color: cyan,
            fontSize: size * .39,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
    return ClipOval(
      child: SizedBox.square(
        dimension: size,
        child:
            url != null &&
                url.scheme == 'https' &&
                url.host.isNotEmpty &&
                url.userInfo.isEmpty
            ? Image.network(
                url.toString(),
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round(),
                errorBuilder: (_, _, _) => placeholder,
                frameBuilder: (_, image, frame, _) =>
                    frame == null ? placeholder : image,
              )
            : placeholder,
      ),
    );
  }
}
