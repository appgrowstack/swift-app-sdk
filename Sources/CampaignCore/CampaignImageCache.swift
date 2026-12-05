import Foundation

@MainActor
final class CampaignImageCache {
    private let images: any CampaignImagePrefetching
    private(set) var ready: Set<URL> = []

    init(images: any CampaignImagePrefetching) {
        self.images = images
    }

    func prefetch(_ set: CampaignSet) async {
        for campaign in set.campaigns {
            for value in campaign.values.values {
                guard let image = CampaignImage(json: value), case .url(let url, _, _) = image,
                      !ready.contains(url) else { continue }
                if await images.prefetch(url) { ready.insert(url) }
            }
        }
    }
}
