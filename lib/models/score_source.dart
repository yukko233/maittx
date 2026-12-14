enum ScoreSource {
  divingFish('diving_fish', '水鱼'),
  lxns('lxns', '落雪');

  const ScoreSource(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static ScoreSource fromStorage(dynamic value) {
    return ScoreSource.values.firstWhere(
      (source) => source.storageValue == value,
      orElse: () => ScoreSource.divingFish,
    );
  }
}
