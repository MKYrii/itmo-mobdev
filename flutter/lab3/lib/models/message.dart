class Message {
  final String id, from;
  final String? text, image;
  const Message({required this.id, required this.from, this.text, this.image});
  factory Message.fromJson(Map<String, dynamic> json) {
    final data = (json['data'] as Map?)?.cast<String, dynamic>() ?? {};
    return Message(
      id: '${json['id']}',
      from: '${json['from'] ?? ''}',
      text: (data['Text'] as Map?)?['text'] as String?,
      image: (data['Image'] as Map?)?['link'] as String?,
    );
  }
  Map<String, dynamic> toJson() => {
    'id': id, 'from': from, 'data': text != null
        ? {'Text': {'text': text}}
        : {'Image': {'link': image}},
  };
}
