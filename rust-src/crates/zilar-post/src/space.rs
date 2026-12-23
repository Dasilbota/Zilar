//! The three working colour spaces and their transfer curves.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Space {
    Srgb,
    DisplayP3,
    ProPhoto,
}

impl Space {
    pub fn from_name(name: &str) -> Option<Self> {
        match name {
            "sRGB" => Some(Self::Srgb),
            "Display P3" => Some(Self::DisplayP3),
            "ProPhoto RGB" => Some(Self::ProPhoto),
            _ => None,
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            Self::Srgb => "sRGB",
            Self::DisplayP3 => "Display P3",
            Self::ProPhoto => "ProPhoto RGB",
        }
    }
    pub fn prophoto(self) -> bool {
        self == Self::ProPhoto
    }
    /// Luminance weights (the Y row of the RGB to XYZ matrix).
    pub fn weights(self) -> [f64; 3] {
        match self {
            Self::Srgb => [0.2126, 0.7152, 0.0722],
            Self::DisplayP3 => [0.2289745640697487, 0.6917385218365064, 0.079286914093745],
            Self::ProPhoto => [0.288, 0.7119, 0.0001],
        }
    }
    /// Matrix taking linear RGB of this space to linear Rec.709/sRGB (Bradford), and its inverse.
    pub fn to_709(self) -> ([[f64; 3]; 3], [[f64; 3]; 3]) {
        match self {
            Self::Srgb => (
                [
                    [0.9999917400000001, 5.068173702937884e-16, 2.3159999999960313e-05],
                    [2.1670000000040608e-05, 1.0000403199999996, -7.940000000003995e-06],
                    [3.800000000004252e-07, 1.1920000000040943e-05, 1.00000355],
                ],
                [
                    [1.000008260077023, 2.7605686283324145e-10, -2.3160109082765033e-05],
                    [-2.1669308304562193e-05, 0.9999596815309943, 7.940153544995337e-06],
                    [-3.797434925853041e-07, -1.1919477089851627e-05, 0.9999964499267571],
                ],
            ),
            Self::DisplayP3 => (
                [
                    [1.2248021163013911, -0.22491126147816293, -4.757214845625305e-05],
                    [-0.04192810486322188, 1.0420298966965287, -2.6428971364604474e-06],
                    [-0.019608809230523144, -0.0786321233202687, 1.0983153702407613],
                ],
                [
                    [0.8225365980512392, 0.17753864787992005, 3.605435252044893e-05],
                    [0.03309640723360858, 0.966809161186624, 3.759980488103734e-06],
                    [0.017054668011479323, 0.07238683971934816, 0.9104862134624957],
                ],
            ),
            Self::ProPhoto => (
                [
                    [2.0340626798588866, -0.727592764746963, -0.3068260692698818],
                    [-0.22868941146731234, 1.2317680014826924, -0.0028926564624774066],
                    [-0.00849973254693467, -0.15328915068335006, 1.1615688759268015],
                ],
                [
                    [0.5293363376743782, 0.33017637814584466, 0.14064536165709066],
                    [0.09831587646200843, 0.8734179198701725, 0.028145013687571933],
                    [0.01684788126191993, 0.11767868859864854, 0.8656479990477598],
                ],
            ),
        }
    }
}

/// Encoded value to linear light.
#[inline]
pub fn decode(value: f64, prophoto: bool) -> f64 {
    if prophoto {
        if value < 16.0 / 512.0 { value / 16.0 } else { value.powf(1.8) }
    } else if value <= 0.0031308 * 12.92 {
        value / 12.92
    } else {
        ((value + 0.055) / 1.055).powf(2.4)
    }
}

/// Linear light to encoded value.
#[inline]
pub fn encode(value: f64, prophoto: bool) -> f64 {
    if prophoto {
        if value < 1.0 / 512.0 { value * 16.0 } else { value.powf(1.0 / 1.8) }
    } else if value <= 0.0031308 {
        value * 12.92
    } else {
        1.055 * value.powf(1.0 / 2.4) - 0.055
    }
}

#[inline]
pub fn clamp01(v: f64) -> f64 {
    v.max(0.0).min(1.0)
}
