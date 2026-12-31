#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>

// Main thread only. Only the provider and model cross the Blood boundary.
enum BDProvider {
    BDOffline = 0,
    BDOpenAI = 1,
    BDAnthropic = 2,
    BDCustom = 3
};
void bd_connections_show(void);
void bd_disconnect(void);
int32_t bd_provider(void);
int32_t bd_model_length(void);
int32_t bd_model_byte(int32_t index);

// Native request preparation only. Both values are nil while offline.
NSString * _Nullable bd_endpoint(void);
NSString * _Nullable bd_api_key(void);
